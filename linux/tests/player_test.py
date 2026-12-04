#!/usr/bin/env python3
# CryptBridge (https://github.com/burnersen/CryptBridge)
# Copyright (C) 2026 burnersen
# SPDX-License-Identifier: GPL-3.0-only
#
# Tests of the player service (player.py, written by setup.sh). Starts the
# service on a free local port over a test folder and talks to it like the
# web player does. The ffmpeg tests run only where ffmpeg is installed.
#
#   python3 linux/tests/player_test.py PATH/TO/player.py

import base64
import hashlib
import hmac
import http.client
import importlib.util
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import urllib.parse

PLAYER = sys.argv.pop(1) if len(sys.argv) > 1 else os.environ.get("CB_PLAYER_PY", "")
spec = importlib.util.spec_from_file_location("player", PLAYER)
player = importlib.util.module_from_spec(spec)
spec.loader.exec_module(player)

KEY = os.urandom(32)
READER_KEY = os.urandom(32)
ORIGIN = "https://player.example.org"
HAVE_FFMPEG = bool(shutil.which("ffmpeg") and shutil.which("ffprobe"))


def token(scope="r", path="/", ttl=600, client="web1", key=KEY, user="tester"):
    return player.sign(client, key, {"s": scope, "p": path, "e": int(time.time()) + ttl, "u": user})


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class PlayerTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.mkdtemp()
        cls.root = os.path.join(cls.tmp, "CryptBridge")
        os.makedirs(os.path.join(cls.root, "Films", "Series"))
        os.makedirs(os.path.join(cls.root, "Backup"))
        with open(os.path.join(cls.root, "Films", "clip.bin"), "wb") as f:
            f.write(bytes(range(256)) * 40)  # 10240 bytes
        with open(os.path.join(cls.root, "Films", ".hidden"), "w") as f:
            f.write("x")
        with open(os.path.join(cls.tmp, "outside.txt"), "w") as f:
            f.write("secret")
        os.symlink(os.path.join(cls.tmp, "outside.txt"), os.path.join(cls.root, "Films", "escape.txt"))
        cls.config = os.path.join(cls.tmp, "player.json")
        with open(cls.config, "w") as f:
            json.dump({"clients": [
                {"id": "web1", "key": player.b64e(KEY), "origin": ORIGIN, "admin": True, "name": "test"},
                {"id": "reader", "key": player.b64e(READER_KEY), "origin": "https://other.example.org", "admin": False},
            ]}, f)
        if HAVE_FFMPEG:
            subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "testsrc=size=320x240:rate=25:duration=6",
                            "-f", "lavfi", "-i", "sine=frequency=440:duration=6", "-c:v", "libx264", "-g", "25",
                            "-c:a", "ac3", "-shortest", os.path.join(cls.root, "Films", "movie.mkv")], check=True)
        cls.port = free_port()
        cls.proc = subprocess.Popen([sys.executable, PLAYER, "serve", "--root", cls.root, "--addr", f"127.0.0.1:{cls.port}",
                                     "--config", cls.config, "--work", os.path.join(cls.tmp, "work")],
                                    stderr=subprocess.PIPE, text=True)
        cls.log = []
        threading.Thread(target=lambda: cls.log.extend(cls.proc.stderr), daemon=True).start()
        for _ in range(50):
            try:
                socket.create_connection(("127.0.0.1", cls.port), 0.2).close()
                break
            except OSError:
                time.sleep(0.1)

    @classmethod
    def tearDownClass(cls):
        cls.proc.terminate()
        cls.proc.wait(5)
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def request(self, method, path, tok=None, body=None, headers=None, raw=False):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=30)
        h = dict(headers or {})
        if tok:
            h["Authorization"] = "Bearer " + tok
        data = None
        if body is not None:
            data = body if isinstance(body, bytes) else json.dumps(body).encode()
            h.setdefault("Content-Type", "application/json")
        conn.request(method, path, body=data, headers=h)
        r = conn.getresponse()
        content = r.read()
        conn.close()
        if raw:
            return r, content
        return r.status, (json.loads(content) if content and r.getheader("Content-Type", "").startswith("application/json") else content)

    def op(self, **body):
        return self.request("POST", "/v1/op", token("a"), body)

    # --- tokens ---

    def test_token_logic(self):
        clients = {"web1": {"key": KEY, "admin": True}, "reader": {"key": READER_KEY, "admin": False}}
        _, claims = player.check_token(token(), clients)
        self.assertEqual(claims["paths"], ["/"])
        for bad, status in [("", 401), ("a.b", 401), (token(key=os.urandom(32)), 401), (token(client="nobody"), 401),
                            (token(ttl=-5), 403), (token(ttl=30 * 86400), 403), (token("a", ttl=7200), 403),
                            (token("a", client="reader", key=READER_KEY), 403)]:
            with self.assertRaises(player.Refused) as e:
                player.check_token(bad, clients)
            self.assertEqual(e.exception.status, status, bad)
        _, claims = player.check_token(token(path=["/Films/Series", "Backup", "/Films/Series"]), clients)
        self.assertEqual(claims["paths"], ["/Backup", "/Films/Series"])
        for bad in [[], [1], ["/x"] * (player.MAX_TOKEN_PATHS + 1)]:
            with self.assertRaises(player.Refused):
                player.check_token(token(path=bad), clients)
        with self.assertRaises(player.Refused) as e:
            player.check_token(token("a", path=["/Films"]), clients)  # admins see everything
        self.assertEqual(e.exception.status, 403)
        tampered = token(path="/Films").split(".")
        tampered[1] = player.b64e(json.dumps({"s": "r", "p": "/", "e": int(time.time()) + 600}).encode())
        with self.assertRaises(player.Refused):
            player.check_token(".".join(tampered), clients)

    def test_paths(self):
        self.assertEqual(player.clean_path("Films//a/./b"), "/Films/a/b")
        for bad in ["/../etc", "/Films/../../x", "/a\x00b", "a\\b", "/a\nb"]:
            with self.assertRaises(player.Refused):
                player.clean_path(bad)
        self.assertTrue(player.covers("/Films", "/Films/a.mkv"))
        self.assertFalse(player.covers("/Films", "/Films2/a.mkv"))
        self.assertFalse(player.valid_name(".hidden"))
        self.assertFalse(player.valid_name("a/b"))
        self.assertTrue(player.valid_name("Holiday 2026.mkv"))

    # --- reading ---

    def test_ping_and_refusals(self):
        status, data = self.request("GET", "/v1/ping", token())
        self.assertEqual((status, data["admin"], data["scope"]), (200, True, "r"))
        self.assertEqual(self.request("GET", "/v1/ping")[0], 401)
        self.assertEqual(self.request("GET", "/v1/ping", token(key=os.urandom(32)))[0], 401)
        self.assertEqual(self.request("GET", "/v1/ping", token(ttl=-1))[0], 403)
        self.assertEqual(self.request("GET", "/v1/nothing", token())[0], 404)

    def test_list(self):
        status, data = self.request("GET", "/v1/list?path=/", token())
        self.assertEqual([e["name"] for e in data["entries"]], ["Backup", "Films"])
        status, data = self.request("GET", "/v1/list?path=/Films", token())
        names = [e["name"] for e in data["entries"]]
        self.assertEqual(names[0], "Series")  # folders first
        self.assertNotIn(".hidden", names)
        self.assertEqual(self.request("GET", "/v1/list?path=/Backup", token(path="/Films"))[0], 403)
        self.assertEqual(self.request("GET", "/v1/list?path=/Films/../..", token())[0], 400)

    def test_given_paths(self):
        def claims(paths, mode="given"):
            return {"mode": mode, "paths": paths}
        film = claims(["/Films/movie.mkv"])
        self.assertTrue(player.may_read(film, "/Films/movie.de.srt"))
        self.assertTrue(player.may_read(film, "/Films/movie.vtt"))
        self.assertFalse(player.may_read(film, "/Films/movie2.srt"))
        self.assertFalse(player.may_read(film, "/Films/clip.bin"))
        folder = claims(["/Films"])
        self.assertTrue(player.may_read(folder, "/Films/clip.bin"))
        self.assertFalse(player.may_read(folder, "/Films/Series/a.mkv"))  # a subfolder is not given with its parent
        self.assertTrue(player.may_list_entry(folder, "/Films/clip.bin", False))
        self.assertFalse(player.may_list_entry(folder, "/Films/Series", True))
        self.assertEqual(player.may_list(claims(["/Films/Series"]), "/"), "some")
        self.assertIsNone(player.may_list(claims(["/Films/Series"]), "/Backup"))
        self.assertIsNone(player.may_list(claims(["/Films/movie.mkv"], "file"), "/Films"))
        self.assertFalse(player.may_read(claims(["/Films"], "file"), "/Films/clip.bin"))

        only = token(path=["/Films/Series"])
        status, data = self.request("GET", "/v1/list?path=/", only)
        self.assertEqual((status, [e["name"] for e in data["entries"]]), (200, ["Films"]))
        status, data = self.request("GET", "/v1/list?path=/Films", only)
        self.assertEqual([e["name"] for e in data["entries"]], ["Series"])  # on the way: no files of /Films
        self.assertEqual(self.request("GET", "/v1/list?path=/Films/Series", only)[0], 200)
        self.assertEqual(self.request("GET", "/v1/list?path=/Backup", only)[0], 403)
        self.assertEqual(self.request("GET", "/v1/list?path=/Nowhere", only)[0], 403)  # no hint whether it exists
        t = urllib.parse.quote(only)
        self.assertEqual(self.request("GET", f"/v1/file/Films/clip.bin?t={t}")[0], 403)

        films = token(path=["/Films"])
        status, data = self.request("GET", "/v1/list?path=/Films", films)
        names = [e["name"] for e in data["entries"]]
        self.assertIn("clip.bin", names)
        self.assertNotIn("Series", names)  # a folder that was not given stays hidden
        self.assertEqual(self.request("GET", "/v1/list?path=/Films/Series", films)[0], 403)

        one = urllib.parse.quote(player.sign("web1", KEY, {"s": "r", "f": "/Films/clip.bin", "e": int(time.time()) + 600}))
        self.assertEqual(self.request("GET", f"/v1/file/Films/clip.bin?t={one}", raw=True)[0].status, 200)
        self.assertEqual(self.request("GET", f"/v1/list?path=/Films&t={one}")[0], 403)
        both = player.sign("web1", KEY, {"s": "r", "f": "/Films/clip.bin", "p": "/", "e": int(time.time()) + 600})
        self.assertEqual(self.request("GET", "/v1/list?path=/", both)[0], 401)

    def test_file_and_ranges(self):
        t = urllib.parse.quote(token(path="/Films/clip.bin"))
        r, body = self.request("GET", f"/v1/file/Films/clip.bin?t={t}", raw=True)
        self.assertEqual((r.status, len(body), r.getheader("Accept-Ranges")), (200, 10240, "bytes"))
        r, body = self.request("GET", f"/v1/file/Films/clip.bin?t={t}", headers={"Range": "bytes=256-511"}, raw=True)
        self.assertEqual((r.status, body, r.getheader("Content-Range")), (206, bytes(range(256)), "bytes 256-511/10240"))
        r, body = self.request("GET", f"/v1/file/Films/clip.bin?t={t}", headers={"Range": "bytes=-10"}, raw=True)
        self.assertEqual((r.status, len(body)), (206, 10))
        r, _ = self.request("GET", f"/v1/file/Films/clip.bin?t={t}", headers={"Range": "bytes=99999-"}, raw=True)
        self.assertEqual(r.status, 416)
        r, body = self.request("HEAD", f"/v1/file/Films/clip.bin?t={t}", raw=True)
        self.assertEqual((r.status, r.getheader("Content-Length"), body), (200, "10240", b""))
        self.assertIn("sandbox", r.getheader("Content-Security-Policy"))
        # a token for one file opens no other
        self.assertEqual(self.request("GET", f"/v1/file/Films/escape.txt?t={t}")[0], 403)

    def test_no_escape(self):
        t = urllib.parse.quote(token())
        self.assertEqual(self.request("GET", f"/v1/file/Films/escape.txt?t={t}")[0], 400)  # symlink out of the folder
        self.assertEqual(self.request("GET", f"/v1/file/Films/.hidden?t={t}")[0], 404)
        self.assertEqual(self.request("GET", f"/v1/file/Films/%2e%2e/%2e%2e/outside.txt?t={t}")[0], 400)

    def test_cors(self):
        r, _ = self.request("OPTIONS", "/v1/list", headers={"Origin": ORIGIN, "Access-Control-Request-Method": "GET"}, raw=True)
        self.assertEqual((r.status, r.getheader("Access-Control-Allow-Origin")), (204, ORIGIN))
        r, _ = self.request("OPTIONS", "/v1/list", headers={"Origin": "https://evil.example"}, raw=True)
        self.assertIsNone(r.getheader("Access-Control-Allow-Origin"))
        r, _ = self.request("GET", "/v1/ping", token(), headers={"Origin": ORIGIN}, raw=True)
        self.assertEqual(r.getheader("Access-Control-Allow-Origin"), ORIGIN)

    # --- changing ---

    def test_changes_need_admin(self):
        self.assertEqual(self.request("POST", "/v1/op", token("r"), {"op": "mkdir", "path": "/Backup", "name": "x"})[0], 403)
        reader = token("a", client="reader", key=READER_KEY)
        self.assertEqual(self.request("POST", "/v1/op", reader, {"op": "mkdir", "path": "/Backup", "name": "x"})[0], 403)

    def test_file_manager(self):
        status, data = self.op(op="mkdir", path="/Backup", name="New")
        self.assertEqual((status, data["path"]), (200, "/Backup/New"))
        self.assertEqual(self.op(op="mkdir", path="/Backup", name="New")[0], 409)
        self.assertEqual(self.op(op="mkdir", path="/Backup", name="../x")[0], 400)
        self.assertEqual(self.op(op="mkdir", path="/", name="Vault2")[0], 400)
        with open(os.path.join(self.root, "Backup", "a.txt"), "w") as f:
            f.write("a")
        self.assertEqual(self.op(op="rename", path="/Backup/a.txt", name="b.txt")[1]["path"], "/Backup/b.txt")
        self.assertEqual(self.op(op="move", path="/Backup/b.txt", to="/Backup/New")[1]["path"], "/Backup/New/b.txt")
        self.assertEqual(self.op(op="move", path="/Backup/New/b.txt", to="/Films")[0], 409)  # other vault
        self.assertEqual(self.op(op="move", path="/Backup/New", to="/Backup/New")[0], 400)  # into itself
        self.assertEqual(self.op(op="rename", path="/Backup", name="X")[0], 403)  # a vault itself
        status, data = self.op(op="trash", path="/Backup/New/b.txt")
        slot = data["path"]
        self.assertTrue(slot.startswith("/Backup/.trash/"))
        self.assertFalse(os.path.exists(os.path.join(self.root, "Backup", "New", "b.txt")))
        names = [e["name"] for e in self.request("GET", "/v1/list?path=/Backup", token("a"))[1]["entries"]]
        self.assertNotIn(".trash", names)
        status, data = self.request("GET", "/v1/trash?vault=Backup", token("a"))
        self.assertEqual([(e["path"], e["name"], e["from"]) for e in data["entries"]], [(slot, "b.txt", "/Backup/New/b.txt")])
        self.assertEqual(self.request("GET", "/v1/trash?vault=Backup", token("r"))[0], 403)
        self.assertEqual(self.request("GET", "/v1/trash?vault=Backup/New", token("a"))[0], 400)
        self.assertEqual(self.op(op="restore", path=slot)[1]["path"], "/Backup/New/b.txt")
        slot = self.op(op="trash", path="/Backup/New/b.txt")[1]["path"]
        self.assertEqual(self.op(op="delete", path="/Backup/New")[0], 400)  # only from the trash
        self.assertEqual(self.op(op="delete", path=slot)[0], 200)
        self.assertEqual(os.listdir(os.path.join(self.root, "Backup", ".trash")), [])

    def test_purge(self):
        store = player.Store(self.root)
        os.makedirs(os.path.join(self.root, "Films", "Old"), exist_ok=True)
        with open(os.path.join(self.root, "Films", "Old", "x"), "w") as f:
            f.write("x")
        slot = player.trash(store, "/Films/Old")
        player.purge_trash(store, now=time.time() + 29 * 86400)
        self.assertTrue(os.path.isdir(store.real(slot)))
        player.purge_trash(store, now=time.time() + 31 * 86400)
        self.assertFalse(os.path.exists(store.real(slot)))

    def test_upload(self):
        t = token("a")
        data = os.urandom(3000)
        self.assertEqual(self.request("PUT", "/v1/upload?path=/Backup/up.bin&offset=0", t, data[:1000])[0], 200)
        status, answer = self.request("PUT", "/v1/upload?path=/Backup/up.bin&offset=500", t, data[1000:2000])
        self.assertEqual((status, answer["have"]), (409, 1000))
        self.assertEqual(self.request("PUT", "/v1/upload?path=/Backup/up.bin&offset=1000", t, data[1000:2000])[0], 200)
        status, answer = self.request("PUT", "/v1/upload?path=/Backup/up.bin&offset=2000&done=1", t, data[2000:])
        self.assertEqual((status, answer["path"]), (200, "/Backup/up.bin"))
        with open(os.path.join(self.root, "Backup", "up.bin"), "rb") as f:
            self.assertEqual(f.read(), data)
        self.assertEqual(self.request("PUT", "/v1/upload?path=/Backup/up.bin&offset=0", t, b"x")[0], 409)
        self.assertEqual(self.request("PUT", "/v1/upload?path=/Backup/.evil&offset=0", t, b"x")[0], 404)
        self.assertEqual(self.request("PUT", "/v1/upload?path=/Backup/x.bin&offset=0", token("r"), b"x")[0], 403)

    # --- ffmpeg ---

    def wait_job(self, job_id):
        for _ in range(300):
            jobs = self.request("GET", "/v1/jobs", token("a"))[1]["jobs"]
            job = next(j for j in jobs if j["id"] == job_id)
            if job["state"] in ("done", "failed", "cancelled"):
                return job
            time.sleep(0.1)
        self.fail("job did not finish")

    @unittest.skipUnless(HAVE_FFMPEG, "no ffmpeg")
    def test_probe_remux_cut(self):
        status, info = self.request("GET", "/v1/probe?path=/Films/movie.mkv", token())
        self.assertEqual(status, 200)
        self.assertEqual([s["codec"] for s in info["streams"]], ["h264", "ac3"])
        self.assertAlmostEqual(info["duration"], 6, delta=0.5)

        status, data = self.request("POST", "/v1/job", token("a"), {"kind": "remux", "path": "/Films/movie.mkv"})
        job = self.wait_job(data["job"]["id"])
        self.assertEqual((job["state"], job["result"]), ("done", ["/Films/movie.mp4"]), job)
        streams = self.request("GET", "/v1/probe?path=/Films/movie.mp4", token())[1]["streams"]
        self.assertEqual([s["codec"] for s in streams], ["h264", "aac"])  # AC3 became AAC, picture untouched

        body = {"kind": "cut", "path": "/Films/movie.mp4", "segments": [[0, 2], [4, 6]], "join": True}
        job = self.wait_job(self.request("POST", "/v1/job", token("a"), body)[1]["job"]["id"])
        self.assertEqual((job["state"], job["result"]), ("done", ["/Films/movie-cut.mp4"]), job)
        cut = self.request("GET", "/v1/probe?path=/Films/movie-cut.mp4", token())[1]
        # Lossless: every part starts at the key frame before its start, so it can be a little longer.
        self.assertTrue(3.8 <= cut["duration"] <= 5.5, cut["duration"])

        body = {"kind": "cut", "path": "/Films/movie.mkv", "segments": [[1, 3]], "trash_original": True}
        job = self.wait_job(self.request("POST", "/v1/job", token("a"), body)[1]["job"]["id"])
        self.assertEqual((job["state"], job["result"]), ("done", ["/Films/movie-cut.mkv"]), job)
        self.assertFalse(os.path.exists(os.path.join(self.root, "Films", "movie.mkv")))  # in the trash now
        self.assertEqual(os.listdir(os.path.join(self.tmp, "work")), [])

        bad = {"kind": "cut", "path": "/Films/movie.mp4", "segments": [[3, 1]]}
        self.assertEqual(self.request("POST", "/v1/job", token("a"), bad)[0], 400)
        self.assertEqual(self.request("POST", "/v1/job", token("r"), {"kind": "remux", "path": "/Films/movie.mp4"})[0], 403)


if __name__ == "__main__":
    unittest.main(verbosity=1)

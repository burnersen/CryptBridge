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
import socketserver
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PLAYER = sys.argv.pop(1) if len(sys.argv) > 1 else os.environ.get("CB_PLAYER_PY", "")
spec = importlib.util.spec_from_file_location("player", PLAYER)
player = importlib.util.module_from_spec(spec)
spec.loader.exec_module(player)

KEY = os.urandom(32)
READER_KEY = os.urandom(32)
ORIGIN = "https://player.example.org"
HAVE_FFMPEG = bool(shutil.which("ffmpeg") and shutil.which("ffprobe"))
HAVE_YTDLP = bool(shutil.which("yt-dlp"))


def token(scope="r", path="/", ttl=600, client="web1", key=KEY, user="tester"):
    return player.sign(client, key, {"s": scope, "p": path, "e": int(time.time()) + ttl, "u": user})


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class Site(BaseHTTPRequestHandler):
    """A web site to load from: files, a page, a redirect, one behind a login."""
    files = {}

    def log_message(self, *args):
        pass

    def do_GET(self):
        path = self.path.split("?")[0]
        if path == "/moved":
            self.send_response(302)
            self.send_header("Location", "/big.mp4")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if path == "/members.mp4" and "session=letmein" not in self.headers.get("Cookie", ""):
            self.send_response(403)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        body, ctype = self.files.get(path.replace("/members.mp4", "/big.mp4"), (None, None))
        if body is None:
            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


class UnixHTTP(socketserver.ThreadingMixIn, socketserver.UnixStreamServer):
    daemon_threads = True


class RC(BaseHTTPRequestHandler):
    """The control connection of a mount (rclone --rc), as far as /v1/refresh uses it."""
    seen = []
    queue = []

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        RC.seen.append((self.path, json.loads(body or b"{}")))
        out = json.dumps({"queue": RC.queue} if self.path == "/vfs/queue" else {"forgotten": []}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(out)))
        self.end_headers()
        self.wfile.write(out)

    def address_string(self):
        return "rc"

    def log_message(self, *args):
        pass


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
        big = os.path.join(cls.tmp, "big.mp4")
        if HAVE_FFMPEG:
            # Over 5 MB: lossless picture of noise.
            subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "nullsrc=size=640x360:rate=25:duration=3,geq=random(1)*255:128:128",
                            "-c:v", "libx264", "-qp", "0", "-preset", "ultrafast", "-pix_fmt", "yuv420p", big], check=True)
            with open(big, "rb") as f:
                Site.files["/big.mp4"] = (f.read(), "video/mp4")
        Site.files["/small.mp4"] = (os.urandom(1024 * 1024), "video/mp4")
        Site.files["/noise.bin"] = (os.urandom(6 * 1024 * 1024), "application/octet-stream")
        Site.files["/page.html"] = (b'<html><body><video src="big.mp4"></video></body></html>', "text/html; charset=utf-8")
        cls.site = ThreadingHTTPServer(("127.0.0.1", 0), Site)
        cls.site_url = f"http://127.0.0.1:{cls.site.server_address[1]}"
        threading.Thread(target=cls.site.serve_forever, daemon=True).start()
        cls.logins = os.path.join(cls.tmp, "logins")
        os.makedirs(cls.logins, mode=0o700)
        # A vault file of setup and a fake control socket of its mount (rclone --rc) for /v1/refresh.
        cls.vaults = os.path.join(cls.tmp, "vaults")
        os.makedirs(cls.vaults)
        with open(os.path.join(cls.vaults, "1"), "w") as f:
            f.write("# vault 1\nCB_VAULT_NAME=Films\nCB_SERVICE=pcloud\n")
        with open(os.path.join(cls.vaults, "2"), "w") as f:
            f.write("CB_VAULT_NAME=My\\ Backup\n")
        cls.rcdir = os.path.join(cls.tmp, "run")
        os.makedirs(os.path.join(cls.rcdir, "1"))
        cls.rc = UnixHTTP(os.path.join(cls.rcdir, "1", "rc.sock"), RC)
        threading.Thread(target=cls.rc.serve_forever, daemon=True).start()
        cls.port = free_port()
        cls.proc = subprocess.Popen([sys.executable, PLAYER, "serve", "--root", cls.root, "--addr", f"127.0.0.1:{cls.port}",
                                     "--config", cls.config, "--work", os.path.join(cls.tmp, "work"),
                                     "--logins", cls.logins, "--allow-local-fetch", "yes",
                                     "--vaults", cls.vaults, "--rc", cls.rcdir],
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
        cls.site.shutdown()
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

    def test_remove_for_good(self):
        os.makedirs(os.path.join(self.root, "Backup", "Gone", "Deep"))
        for name in ("Backup/y.txt", "Backup/Gone/Deep/x.txt"):
            with open(os.path.join(self.root, name), "w") as f:
                f.write("x")
        self.assertEqual(self.op(op="remove", path="/Backup/y.txt"), (200, {"ok": True, "path": ""}))
        self.assertFalse(os.path.exists(os.path.join(self.root, "Backup", "y.txt")))
        self.assertEqual(self.op(op="remove", path="/Backup/Gone")[0], 200)  # a folder with all it holds
        self.assertFalse(os.path.exists(os.path.join(self.root, "Backup", "Gone")))
        self.assertEqual(self.op(op="remove", path="/Backup")[0], 403)  # never a vault itself
        self.assertEqual(self.op(op="remove", path="/Backup/.trash")[0], 403)
        self.assertEqual(self.op(op="remove", path="/Backup/nothing.txt")[0], 404)
        self.assertEqual(self.request("POST", "/v1/op", token("r"), {"op": "remove", "path": "/Films/clip.bin"})[0], 403)
        self.assertTrue(os.path.exists(os.path.join(self.root, "Films", "clip.bin")))
        self.assertTrue(self.request("GET", "/v1/ping", token())[1]["remove"])

    def test_uploads(self):
        folder = os.path.join(self.root, "Films", "Up")
        os.makedirs(folder)
        for name in ("big.mp4", "big.mp4.8ed55ed7.partial", "old.mp4.0a1b2c3d.partial", "done.mp4"):
            with open(os.path.join(folder, name), "w") as f:
                f.write("x")
        RC.queue = [{"name": "Up/big.mp4", "id": 1, "size": 1, "expiry": 0, "tries": 0, "delay": 5, "uploading": True}]
        try:
            entries = {e["name"]: e for e in self.request("GET", "/v1/list?path=/Films/Up", token())[1]["entries"]}
            self.assertTrue(entries["big.mp4"].get("uploading"))
            self.assertNotIn("big.mp4.8ed55ed7.partial", entries)  # rclone's half upload, while it runs
            self.assertIn("old.mp4.0a1b2c3d.partial", entries)  # left behind: visible, so it can be deleted
            self.assertNotIn("uploading", entries["done.mp4"])
            self.assertEqual(self.op(op="rename", path="/Films/Up/big.mp4", name="b.mp4"), (409, {"error": "still uploading to the cloud"}))
            self.assertEqual(self.op(op="remove", path="/Films/Up")[0], 409)  # a folder with an upload in it
            self.assertEqual(self.op(op="move", path="/Films/Up/big.mp4", to="/Films")[0], 409)
            self.assertEqual(self.op(op="rename", path="/Films/Up/done.mp4", name="d.mp4")[0], 200)
        finally:
            RC.queue = []
        self.assertEqual(self.op(op="rename", path="/Films/Up/big.mp4", name="b.mp4")[0], 200)  # done uploading
        self.assertEqual(self.op(op="remove", path="/Films/Up")[0], 200)

    def test_refresh(self):
        RC.seen.clear()
        self.assertEqual(self.request("GET", "/v1/refresh?path=/Films/Series", token()), (200, {"ok": True}))
        self.assertEqual(RC.seen, [("/vfs/forget", {"dir": "Series"})])
        self.assertEqual(self.request("GET", "/v1/refresh?path=/Films", token()), (200, {"ok": True}))
        self.assertEqual(RC.seen[-1], ("/vfs/forget", {}))
        # A vault without a running mount (no socket): nothing to forget, no error.
        self.assertEqual(self.request("GET", "/v1/refresh?path=/Backup", token()), (200, {"ok": False}))
        self.assertEqual(self.request("GET", "/v1/refresh?path=/Films/.hidden", token())[0], 403)

    @unittest.skipUnless(HAVE_FFMPEG, "no ffmpeg")
    def test_probe_remux_cut(self):
        status, info = self.request("GET", "/v1/probe?path=/Films/movie.mkv", token())
        self.assertEqual(status, 200)
        self.assertEqual([s["codec"] for s in info["streams"]], ["h264", "ac3"])
        self.assertAlmostEqual(info["duration"], 6, delta=0.5)
        video, audio = info["streams"][0], info["streams"][1]
        self.assertTrue(video["fps"] and video["fps"] > 0, video)  # details for the web player
        self.assertTrue(audio["sample_rate"] and audio["sample_rate"] > 0, audio)
        self.assertTrue(info["bit_rate"] and info["bit_rate"] > 0, info)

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

        # 0.19.0: delete the original for good, no trash on the way.
        trashed = len(os.listdir(os.path.join(self.root, "Films", ".trash")))
        body = {"kind": "cut", "path": "/Films/movie-cut.mp4", "segments": [[0, 2]], "delete_original": True}
        job = self.wait_job(self.request("POST", "/v1/job", token("a"), body)[1]["job"]["id"])
        self.assertEqual((job["state"], job["message"]), ("done", "original deleted"), job)
        self.assertFalse(os.path.exists(os.path.join(self.root, "Films", "movie-cut.mp4")))
        self.assertEqual(len(os.listdir(os.path.join(self.root, "Films", ".trash"))), trashed)

        bad = {"kind": "cut", "path": "/Films/movie.mp4", "segments": [[3, 1]]}
        self.assertEqual(self.request("POST", "/v1/job", token("a"), bad)[0], 400)
        self.assertEqual(self.request("POST", "/v1/job", token("r"), {"kind": "remux", "path": "/Films/movie.mp4"})[0], 403)

    # --- loading from the internet ---

    def test_public_url(self):
        for url in ("http://127.0.0.1/x.mp4", "http://10.1.2.3/x", "http://192.168.0.5/", "http://[::1]/", "http://localhost/x",
                    "http://169.254.169.254/latest"):
            with self.assertRaises(player.Refused) as e:
                player.public_url(url)
            self.assertEqual(e.exception.status, 403, url)
        for url in ("ftp://example.org/x", "file:///etc/passwd", "javascript:alert(1)", "", "http://exa mple.org/"):
            with self.assertRaises(player.Refused) as e:
                player.public_url(url)
            self.assertEqual(e.exception.status, 400, url)
        self.assertEqual([player.site_of(d) for d in (".youtube.com", "www.example.org", "news.bbc.co.uk", "a.b.example.com")],
                         ["youtube.com", "example.org", "bbc.co.uk", "example.com"])
        self.assertEqual(player.ytdlp_error("Sign in to confirm you're not a bot. Use --cookies"), "the site only shows this video to logged-in users")
        self.assertEqual(player.ytdlp_error("Unsupported URL: https://example.org/"), "no video found at this address")
        self.assertEqual(player.ytdlp_error("something new"), "yt-dlp: something new")

    def fetch(self, url, name="", folder="/Backup"):
        status, data = self.request("POST", "/v1/job", token("a"), {"kind": "fetch", "path": folder, "url": url, "name": name})
        self.assertEqual(status, 200, data)
        self.assertEqual(data["job"]["source"], "127.0.0.1")
        return self.wait_job(data["job"]["id"])

    def assert_no_leftovers(self):
        self.assertEqual(os.listdir(os.path.join(self.tmp, "work")), [])
        self.assertEqual([n for n in os.listdir(os.path.join(self.root, "Backup")) if n.startswith(".")], [])

    def test_fetch_refused(self):
        before = sorted(os.listdir(os.path.join(self.root, "Backup")))
        job = self.fetch(self.site_url + "/small.mp4")
        self.assertEqual(job["state"], "failed")
        self.assertIn("smaller than 5 MB", job["message"])
        job = self.fetch(self.site_url + "/nothing.mp4")
        self.assertEqual((job["state"], job["message"]), ("failed", "the site answered 404 Not Found"))
        if HAVE_FFMPEG:
            job = self.fetch(self.site_url + "/noise.bin")
            self.assertEqual((job["state"], job["message"]), ("failed", "the download is no video (deleted)"))
        if not HAVE_YTDLP:
            job = self.fetch(self.site_url + "/page.html")
            self.assertEqual(job["state"], "failed")
            self.assertIn("yt-dlp is needed", job["message"])
        self.assertEqual(sorted(os.listdir(os.path.join(self.root, "Backup"))), before)
        self.assert_no_leftovers()
        bad = [{"kind": "fetch", "path": "/", "url": self.site_url + "/big.mp4"},
               {"kind": "fetch", "path": "/Backup", "url": "ftp://example.org/x"},
               {"kind": "fetch", "path": "/Backup", "url": self.site_url + "/big.mp4", "name": "../x"},
               {"kind": "fetch", "path": "/Films/clip.bin", "url": self.site_url + "/big.mp4"}]
        for body in bad:
            self.assertEqual(self.request("POST", "/v1/job", token("a"), body)[0], 400, body)
        self.assertEqual(self.request("POST", "/v1/job", token("r"), {"kind": "fetch", "path": "/Backup", "url": self.site_url})[0], 403)

    @unittest.skipUnless(HAVE_FFMPEG, "no ffmpeg")
    def test_fetch_and_logins(self):
        job = self.fetch(self.site_url + "/moved", name="Holiday")
        self.assertEqual((job["state"], job["result"]), ("done", ["/Backup/Holiday.mp4"]), job)
        self.assertEqual(os.path.getsize(os.path.join(self.root, "Backup", "Holiday.mp4")), len(Site.files["/big.mp4"][0]))
        job = self.fetch(self.site_url + "/big.mp4")
        self.assertEqual(job["result"], ["/Backup/big.mp4"])
        self.assert_no_leftovers()

        # Behind a login: refused without the cookie, loaded with it.
        job = self.fetch(self.site_url + "/members.mp4")
        self.assertEqual(job["state"], "failed")
        self.assertIn("403", job["message"])  # by the player itself, or by yt-dlp where it is installed
        text = "# Netscape HTTP Cookie File\n127.0.0.1\tFALSE\t/\tFALSE\t0\tsession\tletmein\n" \
               "#HttpOnly_.example.org\tTRUE\t/\tTRUE\t4102444800\tid\tx1\nnot a cookie line\n"
        self.assertEqual(self.request("POST", "/v1/logins", token("r"), {"text": text})[0], 403)
        reader = token("a", client="reader", key=READER_KEY)
        self.assertEqual(self.request("POST", "/v1/logins", reader, {"text": text})[0], 403)
        status, data = self.request("POST", "/v1/logins", token("a"), {"text": text})
        self.assertEqual((status, data["sites"]), (200, ["0.1", "example.org"]))
        self.assertEqual(oct(os.stat(os.path.join(self.logins, "example.org.txt")).st_mode & 0o777), "0o600")
        logins = self.request("GET", "/v1/logins", token("a"))[1]["logins"]
        self.assertEqual([(x["site"], x["cookies"]) for x in logins], [("0.1", 1), ("example.org", 1)])
        self.assertEqual(self.request("GET", "/v1/logins", token("r"))[0], 403)
        self.assertEqual(self.request("POST", "/v1/logins", token("a"), {"text": "nothing here"})[0], 422)
        job = self.fetch(self.site_url + "/members.mp4")
        self.assertEqual((job["state"], job["result"]), ("done", ["/Backup/members.mp4"]), job)
        self.assertEqual(self.request("POST", "/v1/logins/delete", token("a"), {"site": "../x"})[0], 400)
        self.assertEqual(self.request("POST", "/v1/logins/delete", token("a"), {"site": "0.1"})[0], 200)
        self.assertEqual(self.request("POST", "/v1/logins/delete", token("a"), {"site": "0.1"})[0], 404)
        self.assert_no_leftovers()

        if HAVE_YTDLP:
            job = self.fetch(self.site_url + "/page.html", name="From a page")
            self.assertEqual((job["state"], job["result"]), ("done", ["/Backup/From a page.mp4"]), job)
            self.assert_no_leftovers()

        # Finished jobs can be taken off the list, one or all.
        jobs = self.request("GET", "/v1/jobs", token("a"))[1]["jobs"]
        self.assertEqual(self.request("POST", "/v1/job/forget", token("a"), {"id": jobs[0]["id"]})[0], 200)
        self.assertEqual(self.request("POST", "/v1/job/forget", token("a"), {"id": jobs[0]["id"]})[0], 404)
        self.assertEqual(self.request("POST", "/v1/job/forget", token("r"), {"all": True})[0], 403)
        self.assertEqual(self.request("POST", "/v1/job/forget", token("a"), {"all": True})[0], 200)
        self.assertEqual(self.request("GET", "/v1/jobs", token("a"))[1]["jobs"], [])


if __name__ == "__main__":
    unittest.main(verbosity=1)

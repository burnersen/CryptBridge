// CryptBridge (https://github.com/burnersen/CryptBridge)
// Copyright (C) 2026 burnersen
// SPDX-License-Identifier: GPL-3.0-only
//
// Checks the rescue page's reading of rclone crypt vaults against real
// rclone: rclone writes vaults in every kind of name encryption, and the
// page's code must get every name and every byte back.
//
// Run:  CRYPTBRIDGE_TEST_RCLONE=/path/to/rclone node --test rescue/test/
// Without rclone the tests are skipped, except in CI, where that is an error.

import test from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, readdirSync, statSync, openSync, readSync, closeSync, rmSync } from "node:fs";
import { randomBytes, createHash } from "node:crypto";
import os from "node:os";
import path from "node:path";
import { loadCrypt } from "./load.mjs";

const rclone = process.env.CRYPTBRIDGE_TEST_RCLONE || "";
const crypt = loadCrypt();

if (!rclone && process.env.CI) {
  test("rclone for the tests", () => assert.fail("CRYPTBRIDGE_TEST_RCLONE is not set"));
}
const withRclone = rclone ? test : test.skip;

// The files of every test vault: sizes around the 64 KiB block border,
// names with spaces, dots, other alphabets and at the length limit.
const BLOCK = 64 * 1024;
const plainFiles = {
  "empty.txt": Buffer.alloc(0),
  "one byte.bin": Buffer.from([7]),
  "hello.txt": Buffer.from("Hello from the vault!\n"),
  "exactly one block.dat": randomBytes(BLOCK),
  "one block and a byte.dat": randomBytes(BLOCK + 1),
  "three blocks and a bit.dat": randomBytes(3 * BLOCK + 12345),
  "Films/Ein Film (2024).mkv": randomBytes(200_000),
  "Films/Serie/S01E01 - Der Anfang.mkv": randomBytes(70_000),
  "Dokumente/Größe und Maße – Übersicht.txt": Buffer.from("äöüß\n"),
  "Dokumente/日本語のファイル.txt": Buffer.from("こんにちは\n"),
  "Dokumente/emoji 😀 name.txt": Buffer.from("smile\n"),
  "Dokumente/.hidden": Buffer.from("dot file\n"),
  "Dokumente/UPPER and lower 0123456789.TXT": Buffer.from("case\n"),
  "deep/a/b/c/d/e/f.txt": Buffer.from("deep\n"),
  ["long/" + "n".repeat(120) + ".txt"]: Buffer.from("long name\n"),
};

const vaults = [
  { name: "defaults", password: "correct horse battery staple", salt: "a second password" },
  { name: "no salt", password: "K7mQ2xYzAbCdEfGhJkLmNpQrStUvWxYz", salt: "" },
  { name: "awkward keys", password: `pä"ss $HOME %PATH% \`x\` ' \\ !`, salt: "sälz 塩 ^&|<>" },
  { name: "base64 names", password: "pw-base64", salt: "salt", filenameEncoding: "base64" },
  { name: "base32768 names", password: "pw-base32768", salt: "salt", filenameEncoding: "base32768" },
  { name: "plain folder names", password: "pw-dirs", salt: "salt", directoryNameEncryption: false },
  { name: "obfuscated names", password: "pw-obfuscate", salt: "salt", filenameEncryption: "obfuscate" },
  { name: "obfuscated names, plain folders", password: "pw-obfuscate-2", salt: "", filenameEncryption: "obfuscate", directoryNameEncryption: false },
  { name: "names not encrypted", password: "pw-off", salt: "salt", filenameEncryption: "off" },
  { name: "names not encrypted, own ending", password: "pw-off-2", salt: "salt", filenameEncryption: "off", suffix: ".locked" },
  { name: "names not encrypted, no ending", password: "pw-off-3", salt: "", filenameEncryption: "off", suffix: "none" },
];

function settingsOf(vault) {
  return {
    password: vault.password,
    salt: vault.salt,
    filenameEncryption: vault.filenameEncryption || "standard",
    directoryNameEncryption: vault.directoryNameEncryption !== false,
    filenameEncoding: vault.filenameEncoding || "base32",
    suffix: vault.suffix || ".bin",
  };
}

// makeVault lets rclone encrypt plainFiles into a new folder and returns it.
function makeVault(root, vault) {
  const plainDir = path.join(root, "plain");
  const vaultDir = path.join(root, "vault");
  const conf = path.join(root, "rclone.conf");
  for (const [name, content] of Object.entries(plainFiles)) {
    const target = path.join(plainDir, name);
    mkdirSync(path.dirname(target), { recursive: true });
    writeFileSync(target, content);
  }
  mkdirSync(vaultDir, { recursive: true });
  const s = settingsOf(vault);
  const obscure = (text) => execFileSync(rclone, ["obscure", "-"], { input: text, encoding: "utf8" }).trim();
  const lines = [
    "[v]",
    "type = crypt",
    "remote = " + vaultDir,
    "filename_encryption = " + s.filenameEncryption,
    "directory_name_encryption = " + s.directoryNameEncryption,
    "filename_encoding = " + s.filenameEncoding,
    "suffix = " + s.suffix,
    "password = " + obscure(s.password),
  ];
  if (s.salt) lines.push("password2 = " + obscure(s.salt));
  writeFileSync(conf, lines.join("\n") + "\n");
  execFileSync(rclone, ["--config", conf, "copy", plainDir, "v:"], { stdio: "pipe" });
  return vaultDir;
}

// walk lists the files below dir as arrays of path parts.
function walk(dir, parts = []) {
  const found = [];
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    if (entry.isDirectory()) found.push(...walk(path.join(dir, entry.name), [...parts, entry.name]));
    else found.push([...parts, entry.name]);
  }
  return found;
}

function sourceOf(file) {
  const size = statSync(file).size;
  return {
    size,
    async read(offset, length) {
      const buffer = Buffer.alloc(length);
      const fd = openSync(file, "r");
      try {
        const n = readSync(fd, buffer, 0, length, offset);
        return new Uint8Array(buffer.buffer, buffer.byteOffset, n);
      } finally {
        closeSync(fd);
      }
    },
  };
}

async function decryptWhole(opened, file, options) {
  const pieces = [];
  await opened.decryptFile(sourceOf(file), async (piece) => { pieces.push(Buffer.from(piece)); }, options);
  return Buffer.concat(pieces);
}

// readVault opens every file of the vault folder with the page's code and
// returns name -> content.
async function readVault(vaultDir, settings) {
  const opened = crypt.open(settings);
  const result = {};
  for (const parts of walk(vaultDir)) {
    const dirs = parts.slice(0, -1).map((part) => opened.dirName(part));
    const name = opened.fileName(parts[parts.length - 1]);
    assert.ok(dirs.every((dir) => dir !== null) && name !== null, "a name did not open: " + parts.join("/"));
    const file = path.join(vaultDir, ...parts);
    const content = await decryptWhole(opened, file);
    assert.equal(crypt.decryptedSize(statSync(file).size), content.length, "decryptedSize of " + name);
    result[[...dirs, name].join("/")] = content;
  }
  return result;
}

const sha = (buffer) => createHash("sha256").update(buffer).digest("hex");

for (const vault of vaults) {
  withRclone(`a vault written by rclone opens: ${vault.name}`, async () => {
    const root = mkdtempSync(path.join(os.tmpdir(), "cb-rescue-"));
    try {
      const vaultDir = makeVault(root, vault);
      const got = await readVault(vaultDir, settingsOf(vault));
      assert.deepEqual(Object.keys(got).sort(), Object.keys(plainFiles).sort());
      for (const [name, content] of Object.entries(plainFiles)) {
        assert.equal(sha(got[name]), sha(content), "content of " + name);
      }
    } finally {
      rmSync(root, { recursive: true, force: true });
    }
  });
}

withRclone("wrong keys are noticed, in names and in contents", async () => {
  const root = mkdtempSync(path.join(os.tmpdir(), "cb-rescue-"));
  try {
    const vault = vaults[0];
    const vaultDir = makeVault(root, vault);
    const files = walk(vaultDir);

    for (const wrong of [{ password: vault.password + "x" }, { salt: "another salt" }, { salt: "" }]) {
      const opened = crypt.open({ ...settingsOf(vault), ...wrong });
      const names = files.filter((parts) => parts.every((part, i) =>
        (i < parts.length - 1 ? opened.dirName(part) : opened.fileName(part)) !== null));
      // A wrong key passes the padding check of a name about once in 256.
      assert.ok(names.length <= 1, `${names.length} of ${files.length} names opened with wrong keys`);

      const big = files.map((parts) => path.join(vaultDir, ...parts)).find((file) => statSync(file).size > 1000);
      await assert.rejects(decryptWhole(opened, big), (error) => error.kind === "keys");
    }

    // Other name settings with the right keys: the contents open, the names do not.
    const otherEncoding = crypt.open({ ...settingsOf(vault), filenameEncoding: "base64" });
    assert.ok(files.every((parts) => otherEncoding.fileName(parts[parts.length - 1]) === null));
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

withRclone("damaged and foreign files are told apart", async () => {
  const root = mkdtempSync(path.join(os.tmpdir(), "cb-rescue-"));
  try {
    const vault = vaults[0];
    const vaultDir = makeVault(root, vault);
    const opened = crypt.open(settingsOf(vault));
    const files = walk(vaultDir).map((parts) => path.join(vaultDir, ...parts));
    const big = files.find((file) => statSync(file).size > 3 * BLOCK);

    // A byte changed in the second block.
    const changed = Buffer.from(readFileSync(big));
    changed[32 + BLOCK + 16 + 100] ^= 1;
    const changedFile = path.join(root, "changed");
    writeFileSync(changedFile, changed);
    await assert.rejects(decryptWhole(opened, changedFile), (error) => error.kind === "damaged");

    // Cut off inside a block, and right after a block's tag.
    for (const cut of [32 + BLOCK + 16 + 500, 32 + BLOCK + 16 + 16]) {
      const cutFile = path.join(root, "cut");
      writeFileSync(cutFile, readFileSync(big).subarray(0, cut));
      await assert.rejects(decryptWhole(opened, cutFile), (error) => error.kind === "damaged");
    }

    // Not an encrypted file at all.
    const plainFile = path.join(root, "plain.txt");
    writeFileSync(plainFile, "This is an ordinary text file, longer than the header of an encrypted one.");
    await assert.rejects(decryptWhole(opened, plainFile), (error) => error.kind === "format");
    writeFileSync(plainFile, "short");
    await assert.rejects(decryptWhole(opened, plainFile), (error) => error.kind === "format");

    // Only the start of a file, to test keys quickly.
    const start = await decryptWhole(opened, big, { limit: 10 });
    assert.equal(start.length, 10);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("sizes of encrypted files", () => {
  assert.equal(crypt.decryptedSize(31), -1);
  assert.equal(crypt.decryptedSize(32), 0);
  assert.equal(crypt.decryptedSize(32 + 16), -1);
  assert.equal(crypt.decryptedSize(32 + 17), 1);
  assert.equal(crypt.decryptedSize(32 + 16 + BLOCK), BLOCK);
  assert.equal(crypt.decryptedSize(32 + 16 + BLOCK + 17), BLOCK + 1);
});

test("settings that cannot be right are refused", () => {
  assert.throws(() => crypt.open({ password: "" }), (error) => error.kind === "keys");
  assert.throws(() => crypt.open({ password: "x", filenameEncryption: "rot13" }), (error) => error.kind === "format");
  assert.throws(() => crypt.open({ password: "x", filenameEncoding: "base58" }), (error) => error.kind === "format");
});

// CryptBridge (https://github.com/burnersen/CryptBridge)
// Copyright (C) 2026 burnersen
// SPDX-License-Identifier: GPL-3.0-only
//
// Drives the built CryptBridge-Rescue.html in a real browser (Chromium,
// through Playwright) with a vault written by rclone. Not part of the
// automatic tests, because it needs Playwright:
//
//   CRYPTBRIDGE_TEST_RCLONE=/path/to/rclone node rescue/test/page.browser.mjs
//
// It checks both ways the page reads and writes: the folder dialog of
// Chromium (here: the browser's private file system stands in for the
// dialog, which no test can click) and the plain file inputs every browser
// has, with a download per file.

import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createServer } from "node:http";
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, readdirSync, rmSync } from "node:fs";
import { randomBytes, createHash } from "node:crypto";
import { createRequire } from "node:module";
import os from "node:os";
import path from "node:path";
import { rescueDir } from "./load.mjs";

const require = createRequire(import.meta.url);
const { chromium } = require("playwright");

const rclone = process.env.CRYPTBRIDGE_TEST_RCLONE;
assert.ok(rclone, "set CRYPTBRIDGE_TEST_RCLONE to an rclone");
const pageFile = path.join(rescueDir, "..", "windows", "internal", "rescue", "CryptBridge-Rescue.html");

const password = `pä"ss $HOME 'quoted'`;
const salt = "sälz 塩";
const plainFiles = {
  "hello.txt": Buffer.from("Hello from the vault!\n"),
  "empty.txt": Buffer.alloc(0),
  "Films/Ein Film (2024).mkv": randomBytes(5 * 64 * 1024 + 777),
  "Films/Serie/S01E01.mkv": randomBytes(70_000),
  "Dokumente/Größe – Übersicht.txt": Buffer.from("äöüß\n"),
  "Dokumente/日本語.txt": Buffer.from("こんにちは\n"),
};
const sha = (buffer) => createHash("sha256").update(buffer).digest("hex");

const root = mkdtempSync(path.join(os.tmpdir(), "cb-rescue-page-"));
const plainDir = path.join(root, "plain");
const vaultDir = path.join(root, "My vault");
for (const [name, content] of Object.entries(plainFiles)) {
  mkdirSync(path.dirname(path.join(plainDir, name)), { recursive: true });
  writeFileSync(path.join(plainDir, name), content);
}
mkdirSync(vaultDir);
const obscure = (text) => execFileSync(rclone, ["obscure", "-"], { input: text, encoding: "utf8" }).trim();
writeFileSync(path.join(root, "rclone.conf"),
  `[v]\ntype = crypt\nremote = ${vaultDir}\npassword = ${obscure(password)}\npassword2 = ${obscure(salt)}\n`);
execFileSync(rclone, ["--config", path.join(root, "rclone.conf"), "copy", plainDir, "v:"], { stdio: "pipe" });
// A stranger in the vault folder: it must be left out, not stop the page.
writeFileSync(path.join(vaultDir, "desktop.ini"), "not a vault file");

function walk(dir, parts = []) {
  return readdirSync(dir, { withFileTypes: true }).flatMap((entry) => entry.isDirectory()
    ? walk(path.join(dir, entry.name), [...parts, entry.name]) : [[...parts, entry.name]]);
}

const server = createServer((request, response) => {
  response.setHeader("Content-Type", "text/html; charset=utf-8");
  response.end(readFileSync(pageFile));
}).listen(0, "127.0.0.1");
await new Promise((resolve) => server.once("listening", resolve));
const url = `http://127.0.0.1:${server.address().port}/`;

const browser = await chromium.launch();
const problems = [];
async function newPage(context, init) {
  const page = await context.newPage();
  page.on("console", (message) => { if (message.type() === "error") problems.push(message.text()); });
  page.on("pageerror", (error) => problems.push(String(error)));
  // The page promises to talk to nobody: any request but its own is a failure.
  page.on("request", (request) => { if (request.url() !== url && !request.url().startsWith("blob:")) problems.push("request to " + request.url()); });
  if (init) await page.addInitScript(init);
  await page.goto(url);
  return page;
}

try {
  // ---------- the folder dialog (Edge, Chrome) ----------
  {
    const context = await browser.newContext({ locale: "en-US" });
    const page = await newPage(context, () => {
      // The dialogs cannot be clicked by a test: the browser's private file
      // system hands out the same kind of folders.
      window.__picks = [];
      window.showDirectoryPicker = async () => {
        const top = await navigator.storage.getDirectory();
        const next = window.__picks.shift();
        let dir = top;
        for (const part of next.split("/")) dir = await dir.getDirectoryHandle(part, { create: true });
        return dir;
      };
    });
    // Copy the encrypted vault into the browser.
    for (const parts of walk(vaultDir)) {
      const data = readFileSync(path.join(vaultDir, ...parts)).toString("base64");
      await page.evaluate(async ({ parts, data }) => {
        let dir = await (await navigator.storage.getDirectory()).getDirectoryHandle("source", { create: true });
        for (const part of parts.slice(0, -1)) dir = await dir.getDirectoryHandle(part, { create: true });
        const writable = await (await dir.getFileHandle(parts[parts.length - 1], { create: true })).createWritable();
        await writable.write(Uint8Array.from(atob(data), (char) => char.charCodeAt(0)));
        await writable.close();
      }, { parts, data });
    }

    await page.evaluate(() => window.__picks.push("source"));
    await page.click("#pick-folder");
    await page.waitForFunction(() => document.getElementById("folder-state").textContent.includes("files in"));

    // Wrong password first: a clear message, nothing shown.
    await page.fill("#password", password + "x");
    await page.fill("#salt", salt);
    await page.click("#open");
    await page.waitForFunction(() => document.getElementById("open-state").textContent.includes("do not open anything"));
    assert.equal(await page.isVisible("#step-files"), false);

    await page.fill("#password", password);
    await page.click("#open");
    await page.waitForSelector("#step-files:not(.hidden)");
    const summary = await page.textContent("#summary");
    assert.match(summary, /The keys fit\. 6 files/, summary);
    assert.match(await page.textContent("#skipped-title"), /^1 files or folders/);
    assert.match(await page.textContent("#skipped-list"), /desktop\.ini/);

    // A folder inside the vault is refused as the place to save to.
    await page.evaluate(() => window.__picks.push("source/inside"));
    await page.click("#save-all");
    await page.waitForFunction(() => document.getElementById("report-text").textContent.includes("outside the vault folder"));

    for (const round of ["first", "again"]) {
      await page.evaluate(() => window.__picks.push("target"));
      await page.click("#save-all");
      // The report of the first round is still on the page when the second starts.
      await page.waitForFunction((again) => {
        const text = document.getElementById("report-text").textContent;
        return text.startsWith("Done.") && text.includes("already there") === again;
      }, round === "again");
      const report = await page.textContent("#report-text");
      if (round === "first") assert.match(report, /^Done\. 6 files saved\.$/, report);
      else assert.match(report, /^Done\. 0 files saved, 6 were already there\.$/, report);
    }
    const saved = await page.evaluate(async () => {
      const result = {};
      async function read(dir, prefix) {
        for await (const [name, handle] of dir.entries()) {
          if (handle.kind === "directory") {
            await read(handle, prefix + name + "/");
          } else {
            const bytes = new Uint8Array(await (await handle.getFile()).arrayBuffer());
            const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", bytes));
            result[prefix + name] = Array.from(digest, (byte) => byte.toString(16).padStart(2, "0")).join("");
          }
        }
      }
      await read(await (await navigator.storage.getDirectory()).getDirectoryHandle("target"), "");
      return result;
    });
    assert.deepEqual(Object.keys(saved).sort(), Object.keys(plainFiles).sort());
    for (const [name, content] of Object.entries(plainFiles)) assert.equal(saved[name], sha(content), name);
    console.log("ok  folder dialog: wrong keys refused, 6 files saved and identical, second run skips them");
    await context.close();
  }

  // ---------- plain file inputs and downloads (every browser) ----------
  {
    const context = await browser.newContext({ locale: "de-DE", acceptDownloads: true });
    const page = await newPage(context, () => {
      delete window.showDirectoryPicker;
      delete window.showSaveFilePicker;
      window.showDirectoryPicker = undefined;
      window.showSaveFilePicker = undefined;
    });
    assert.match(await page.textContent("#open"), /Tresor öffnen/); // German for a German browser
    await page.setInputFiles("#input-folder", vaultDir);
    await page.waitForFunction(() => document.getElementById("folder-state").textContent.includes("Dateien in"));
    await page.fill("#password", password);
    await page.fill("#salt", salt);
    await page.click("#open");
    await page.waitForSelector("#step-files:not(.hidden)");
    assert.match(await page.textContent("#summary"), /Die Schlüssel passen\. 6 Dateien/);
    assert.equal(await page.isDisabled("#save-all"), true);
    assert.match(await page.textContent("#save-all-hint"), /Microsoft Edge oder Google Chrome/);

    // Into the folder "Films" and save the big film.
    await page.click("#listing button.folder:has-text('Films')");
    const row = page.locator("#listing li", { hasText: "Ein Film (2024).mkv" });
    const [download] = await Promise.all([page.waitForEvent("download"), row.locator("button").click()]);
    assert.equal(download.suggestedFilename(), "Ein Film (2024).mkv");
    const downloaded = readFileSync(await download.path());
    assert.equal(sha(downloaded), sha(plainFiles["Films/Ein Film (2024).mkv"]));

    await page.click("#lang");
    assert.match(await page.textContent("#open"), /Open the vault/);
    assert.match(await page.textContent("#summary"), /The keys fit\. 6 files/);
    console.log("ok  file inputs: German page, folder upload, one file downloaded and identical, language switch");
    await context.close();
  }

  assert.deepEqual(problems, [], "the browser reported problems");
  console.log("ok  no errors, no rule of the page broken, no request to anywhere");
} finally {
  await browser.close();
  server.close();
  rmSync(root, { recursive: true, force: true });
}

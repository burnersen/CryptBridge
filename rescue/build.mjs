// CryptBridge (https://github.com/burnersen/CryptBridge)
// Copyright (C) 2026 burnersen
// SPDX-License-Identifier: GPL-3.0-only
//
// Builds CryptBridge-Rescue.html: one file with everything inside, which
// opens a vault in any web browser. It is written to
// windows/internal/rescue/, where the Windows program picks it up
// (go:embed) and the release workflow attaches it to the release.
//
//   node rescue/build.mjs           build the file
//   node rescue/build.mjs --check   fail if the file in the repository is
//                                   not what the sources give (used by CI)
//
// The build needs nothing but Node: no packages are installed. The three
// libraries in rescue/vendor are unchanged files of their npm packages;
// their SHA-256 is checked here on every build.

import { readFileSync, writeFileSync } from "node:fs";
import { createHash } from "node:crypto";
import { fileURLToPath } from "node:url";
import path from "node:path";

const rescueDir = path.dirname(fileURLToPath(import.meta.url));
const target = path.join(rescueDir, "..", "windows", "internal", "rescue", "CryptBridge-Rescue.html");

// RESCUE_VERSION counts the versions of the rescue file itself. It does not
// follow CryptBridge's version: the file only changes when its own code does.
const RESCUE_VERSION = "1";

// The libraries, exactly as their npm packages deliver them:
// tweetnacl@1.0.3 (nacl-fast.min.js), scrypt-js@3.0.1 (scrypt.js) and
// aes-js@3.1.2 (index.js).
const vendor = [
  ["vendor/tweetnacl-1.0.3.nacl-fast.min.js", "3ec535c004aeeb225785d8e93fb33bf99f52e399bd7dfc01969b5629baea5131"],
  ["vendor/scrypt-js-3.0.1.scrypt.js", "544292934136527d60acc9e337d8c7b953f412e81314aa551a12d4230afd449d"],
  ["vendor/aes-js-3.1.2.index.js", "579277f6e64049ff523b1fd6d6ce1bc9bd2b16b6253dac9862a02665e9bf103d"],
];
const own = ["src/base32768-alphabet.js", "src/crypt.js", "src/app.js"];

const read = (name) => readFileSync(path.join(rescueDir, name), "utf8").replace(/\r\n/g, "\n");
const sha256 = (text, encoding) => createHash("sha256").update(text, "utf8").digest(encoding);

function build() {
  const parts = [];
  for (const [name, want] of vendor) {
    const raw = readFileSync(path.join(rescueDir, name));
    const got = createHash("sha256").update(raw).digest("hex");
    if (got !== want) throw new Error(`${name} has SHA-256 ${got}, expected ${want}: it is not the file of the npm package`);
    parts.push(`// ---- ${name} ----\n` + raw.toString("utf8").replace(/\r\n/g, "\n"));
  }
  for (const name of own) parts.push(`// ---- ${name} ----\n` + read(name));

  // Each library wraps itself in a function; the blank lines keep a
  // comment at the end of one file from swallowing the start of the next.
  const script = "\n" + parts.join("\n;\n") + "\n";
  const style = "\n" + read("src/style.css");
  for (const [what, text] of [["script", script], ["style", style]]) {
    // The page puts both into one <script> and one <style> element.
    if (new RegExp(`</${what}`, "i").test(text) || text.includes("<!--")) {
      throw new Error(`the ${what} contains text that would end its element`);
    }
  }

  // split/join, not replace: the texts contain "$", which replace would read.
  let page = read("src/page.html");
  const fill = (mark, text) => {
    if (page.split(mark).length !== 2) throw new Error(`${mark} must stand in page.html exactly once`);
    page = page.split(mark).join(text);
  };
  fill("{{SCRIPT_HASH}}", "sha256-" + sha256(script, "base64"));
  fill("{{STYLE_HASH}}", "sha256-" + sha256(style, "base64"));
  fill("{{RESCUE_VERSION}}", RESCUE_VERSION);
  fill("{{STYLE}}", style);
  fill("{{SCRIPT}}", script);
  return page;
}

const page = build();
if (process.argv.includes("--check")) {
  let current = "";
  try {
    current = readFileSync(target, "utf8").replace(/\r\n/g, "\n");
  } catch {
    // missing: reported below
  }
  if (current !== page) {
    console.error("windows/internal/rescue/CryptBridge-Rescue.html is not up to date: run  node rescue/build.mjs  and commit the file.");
    process.exit(1);
  }
  console.log("CryptBridge-Rescue.html is up to date.");
} else {
  writeFileSync(target, page);
  console.log(`Built ${path.relative(process.cwd(), target)}: ${Buffer.byteLength(page)} bytes, SHA-256 ${sha256(page, "hex")}`);
}

// CryptBridge (https://github.com/burnersen/CryptBridge)
// Copyright (C) 2026 burnersen
// SPDX-License-Identifier: GPL-3.0-only
//
// Loads the rescue page's scripts the way the browser does: one after the
// other into one global scope, without Node's module system. So the tests
// run exactly the code that ends up in CryptBridge-Rescue.html.

import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";
import vm from "node:vm";

export const rescueDir = path.dirname(path.dirname(fileURLToPath(import.meta.url)));

// The scripts of the page, in the order build.mjs puts them in.
export const scripts = [
  "vendor/tweetnacl-1.0.3.nacl-fast.min.js",
  "vendor/scrypt-js-3.0.1.scrypt.js",
  "vendor/aes-js-3.1.2.index.js",
  "src/base32768-alphabet.js",
  "src/crypt.js",
];

export function loadCrypt() {
  // What a browser gives every script. The typed arrays are Node's own, so
  // that data handed in by a test counts as a Uint8Array inside as well (a
  // fresh context would bring array types of its own).
  const context = vm.createContext({
    TextEncoder, TextDecoder, DOMException, console, setTimeout, clearTimeout,
    ArrayBuffer, Uint8Array, Uint16Array, Uint32Array, Int32Array, Float64Array,
  });
  context.self = context;
  for (const script of scripts) {
    vm.runInContext(readFileSync(path.join(rescueDir, script), "utf8"), context, { filename: script });
  }
  return vm.runInContext("RcloneCrypt", context);
}

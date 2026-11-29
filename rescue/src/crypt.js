// CryptBridge (https://github.com/burnersen/CryptBridge)
// Copyright (C) 2026 burnersen
// SPDX-License-Identifier: GPL-3.0-only
//
// Opens rclone crypt vaults without rclone and without CryptBridge: a
// second, independent reading of the format rclone documents at
// https://rclone.org/crypt/#file-formats. It only ever reads.
//
//   keys      scrypt(password, salt, N=16384, r=8, p=1) gives 80 bytes:
//             32 for the contents, 32 for the names, 16 as the names' tweak.
//             Without a salt, rclone uses a fixed one.
//   contents  "RCLONE\0\0", a 24-byte nonce, then blocks of up to 64 KiB,
//             each sealed with NaCl secretbox (XSalsa20 and Poly1305); the
//             nonce counts up by one per block.
//   names     standard: every part of a path is padded (PKCS#7), encrypted
//             with AES-256 in EME mode and written as base32, base64 or
//             base32768. obfuscate: letters and digits rotated. off: the
//             name with an ending such as ".bin".
//
// The tests (rescue/test) check every one of these against real rclone.
//
// Needs three small libraries loaded before it: tweetnacl (nacl), scrypt-js
// (scrypt) and aes-js (aesjs), and BASE32768_ALPHABET.

/* global nacl, scrypt, aesjs, BASE32768_ALPHABET */

const RcloneCrypt = (() => {
  "use strict";

  const FILE_MAGIC = [0x52, 0x43, 0x4c, 0x4f, 0x4e, 0x45, 0x00, 0x00]; // "RCLONE\0\0"
  const NONCE_SIZE = 24;
  const HEADER_SIZE = FILE_MAGIC.length + NONCE_SIZE;
  const BLOCK_OVERHEAD = 16; // the Poly1305 tag of each block
  const BLOCK_DATA_SIZE = 64 * 1024;
  const BLOCK_SIZE = BLOCK_OVERHEAD + BLOCK_DATA_SIZE;
  const NAME_BLOCK = 16; // AES block size
  const MAX_NAME_BYTES = 2048; // rclone refuses longer encrypted names

  // rclone's salt for vaults made without one (backend/crypt/cipher.go).
  const DEFAULT_SALT = new Uint8Array([
    0xa8, 0x0d, 0xf4, 0x3a, 0x8f, 0xbd, 0x03, 0x08, 0xa7, 0xca, 0xb8, 0x3e, 0x58, 0x1f, 0x86, 0xb1,
  ]);

  const ENCRYPTION = ["standard", "obfuscate", "off"];
  const ENCODING = ["base32", "base64", "base32768"];

  // CryptError tells the page which kind of problem it was, so that it can
  // say something useful: "keys" (wrong password or salt, or not this
  // vault), "damaged" (the file is cut off or changed), "format" (no rclone
  // crypt file at all).
  class CryptError extends Error {
    constructor(kind, message) {
      super(message);
      this.name = "CryptError";
      this.kind = kind;
    }
  }

  const utf8 = new TextEncoder();
  const utf8Strict = new TextDecoder("utf-8", { fatal: true });

  // ---------- keys ----------

  // deriveKeys turns password and salt into the three keys. The password is
  // taken byte for byte as typed, exactly as rclone does.
  function deriveKeys(password, salt) {
    const keys = new Uint8Array(80);
    if (password !== "") {
      const saltBytes = salt === "" || salt == null ? DEFAULT_SALT : utf8.encode(salt);
      keys.set(scrypt.syncScrypt(utf8.encode(password), saltBytes, 16384, 8, 1, 80));
    }
    return { dataKey: keys.slice(0, 32), nameKey: keys.slice(32, 64), nameTweak: keys.slice(64, 80) };
  }

  // ---------- names: EME (Halevi and Rogaway), after github.com/rfjakob/eme ----------

  function multByTwo(input) {
    const out = new Uint8Array(16);
    out[0] = ((input[0] << 1) & 0xff) ^ (input[15] >= 128 ? 135 : 0);
    for (let j = 1; j < 16; j++) {
      out[j] = ((input[j] << 1) & 0xff) | (input[j - 1] >> 7);
    }
    return out;
  }

  function xorInto(out, a, b) {
    for (let i = 0; i < 16; i++) out[i] = a[i] ^ b[i];
  }

  // emeDecrypt decrypts data (a multiple of 16 bytes, at most 128 blocks)
  // with the AES cipher aes under tweak.
  function emeDecrypt(aes, tweak, data) {
    const m = data.length / 16;
    const dec = (block) => Uint8Array.from(aes.decrypt(block));
    const out = new Uint8Array(data.length);

    // L table: L0 = 2 * AESenc(0), then doubled for every further block.
    const table = [];
    let l = Uint8Array.from(aes.encrypt(new Uint8Array(16)));
    for (let i = 0; i < m; i++) {
      l = multByTwo(l);
      table.push(l);
    }

    const block = new Uint8Array(16);
    for (let j = 0; j < m; j++) {
      xorInto(block, data.subarray(j * 16, j * 16 + 16), table[j]);
      out.set(dec(block), j * 16);
    }

    const mp = new Uint8Array(16);
    xorInto(mp, out.subarray(0, 16), tweak);
    for (let j = 1; j < m; j++) xorInto(mp, mp, out.subarray(j * 16, j * 16 + 16));

    const mc = dec(mp);
    let mix = new Uint8Array(16);
    xorInto(mix, mp, mc);
    for (let j = 1; j < m; j++) {
      mix = multByTwo(mix);
      const part = out.subarray(j * 16, j * 16 + 16);
      xorInto(part, part, mix);
    }

    const first = new Uint8Array(16);
    xorInto(first, mc, tweak);
    for (let j = 1; j < m; j++) xorInto(first, first, out.subarray(j * 16, j * 16 + 16));
    out.set(first, 0);

    for (let j = 0; j < m; j++) {
      const part = out.subarray(j * 16, j * 16 + 16);
      part.set(dec(part));
      xorInto(part, part, table[j]);
    }
    return out;
  }

  function pkcs7Unpad(data) {
    if (data.length === 0 || data.length % NAME_BLOCK !== 0) return null;
    const n = data[data.length - 1];
    if (n === 0 || n > NAME_BLOCK) return null;
    for (let i = data.length - n; i < data.length; i++) {
      if (data[i] !== n) return null;
    }
    return data.subarray(0, data.length - n);
  }

  // ---------- names: the three ways of writing the encrypted bytes ----------

  const BASE32HEX = "0123456789abcdefghijklmnopqrstuv";

  // rclone writes base32 ("extended hex" alphabet) in lower case without
  // padding and reads it in any case.
  function decodeBase32(text) {
    if (text.endsWith("=")) return null;
    const lower = text.toLowerCase();
    // Lengths that no number of whole bytes produces are not base32.
    if ([1, 3, 6].includes(lower.length % 8)) return null;
    const out = new Uint8Array(Math.floor((lower.length * 5) / 8));
    let bits = 0, value = 0, at = 0;
    for (const char of lower) {
      const digit = BASE32HEX.indexOf(char);
      if (digit < 0) return null;
      value = (value << 5) | digit;
      bits += 5;
      if (bits >= 8) {
        bits -= 8;
        out[at++] = (value >> bits) & 0xff;
      }
    }
    return out;
  }

  const BASE64URL = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

  // base64 for URLs, without padding.
  function decodeBase64(text) {
    if (text.length % 4 === 1) return null;
    const out = new Uint8Array(Math.floor((text.length * 6) / 8));
    let bits = 0, value = 0, at = 0;
    for (const char of text) {
      const digit = BASE64URL.indexOf(char);
      if (digit < 0) return null;
      value = ((value << 6) | digit) & 0xffff;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        out[at++] = (value >> bits) & 0xff;
      }
    }
    return out;
  }

  // base32768 packs 15 bits into one character of the Unicode plane 0;
  // after github.com/Max-Sum/base32768 (SafeEncoding), which rclone uses.
  // The four smallest characters of the alphabet mark a last character that
  // carries 7 bits only.
  const base32768 = (() => {
    let prepared = null;
    function prepare() {
      const codes = Array.from(BASE32768_ALPHABET, (char) => char.charCodeAt(0)).sort((a, b) => a - b);
      if (codes.length !== 1028) throw new Error("the base32768 alphabet is damaged");
      const decode = new Int32Array(2048).fill(-1);
      codes.slice(4).forEach((code, i) => { decode[code >> 5] = i << 5; });
      codes.slice(0, 4).forEach((code, i) => { decode[code >> 5] = i << 5; });
      return { splitter: codes[4], decode };
    }
    return function decodeBase32768(text) {
      if (!prepared) prepared = prepare();
      const out = [];
      let left = 0, leftBits = 0;
      for (let i = 0; i < text.length; i++) {
        const code = text.charCodeAt(i);
        const base = prepared.decode[code >> 5];
        if (base < 0) return null;
        const value = base | (code & 31);
        if (code < prepared.splitter) { // the last character: 7 bits
          if (leftBits > 0) out.push(((left << (8 - leftBits)) | (value >> (leftBits - 1))) & 0xff);
          return Uint8Array.from(out);
        }
        if (leftBits > 0) {
          out.push(((left << (8 - leftBits)) | (value >> (7 + leftBits))) & 0xff);
          out.push((value >> (leftBits - 1)) & 0xff);
          left = value & ((1 << (leftBits - 1)) - 1);
          leftBits--;
        } else {
          out.push((value >> 7) & 0xff);
          left = value & 0x7f;
          leftBits = 7;
        }
      }
      return Uint8Array.from(out);
    };
  })();

  // ---------- names: obfuscate ----------

  // deobfuscate undoes rclone's "obfuscate": no encryption, only a rotation
  // of letters and digits by an amount that the name itself carries
  // ("123.name") and the key shifts. After deobfuscateSegment in rclone.
  function deobfuscate(text, keySum) {
    const dot = text.indexOf(".");
    if (dot < 0) return null;
    const number = text.slice(0, dot);
    const rest = text.slice(dot + 1);
    if (number === "!") return rest;
    if (!/^[+-]?[0-9]+$/.test(number)) return null;
    const dir = parseInt(number, 10) + keySum;

    let out = "";
    let quoted = false;
    for (const char of rest) {
      const code = char.codePointAt(0);
      if (quoted) {
        out += char;
        quoted = false;
      } else if (char === "!") {
        quoted = true;
      } else if (code >= 0x30 && code <= 0x39) {
        let digit = code - (dir % 9) - 1;
        if (digit < 0x30) digit += 10;
        out += String.fromCodePoint(digit);
      } else if ((code >= 0x41 && code <= 0x5a) || (code >= 0x61 && code <= 0x7a)) {
        let pos = code - 0x41;
        if (pos >= 26) pos -= 6;
        pos -= (dir % 25) + 1;
        if (pos < 0) pos += 52;
        if (pos >= 26) pos += 6;
        out += String.fromCodePoint(0x41 + pos);
      } else if (code >= 0xa0 && code <= 0xff) {
        let latin = code - (dir % 95) - 1;
        if (latin < 0xa0) latin += 96;
        out += String.fromCodePoint(latin);
      } else if (code >= 0x100) {
        const base = code - (code % 256);
        let wide = code - (dir % 127) - 1;
        if (wide < base) wide += 256;
        out += String.fromCodePoint(wide);
      } else {
        out += char;
      }
    }
    return out;
  }

  // ---------- a vault ----------

  // open prepares everything needed to read a vault. settings are the
  // values of the emergency sheet:
  //   password, salt ("" for none),
  //   filenameEncryption ("standard", "obfuscate" or "off"),
  //   directoryNameEncryption (true or false),
  //   filenameEncoding ("base32", "base64" or "base32768"),
  //   suffix (the file ending with "off", usually ".bin"; "none" for none).
  function open(settings) {
    const encryption = settings.filenameEncryption || "standard";
    const encoding = settings.filenameEncoding || "base32";
    if (!ENCRYPTION.includes(encryption)) throw new CryptError("format", "unknown file name encryption: " + encryption);
    if (!ENCODING.includes(encoding)) throw new CryptError("format", "unknown file name encoding: " + encoding);
    if (!settings.password) throw new CryptError("keys", "the password is empty");

    const keys = deriveKeys(settings.password, settings.salt || "");
    const aes = new aesjs.AES(keys.nameKey);
    const keySum = keys.nameKey.reduce((sum, byte) => sum + byte, 0);
    const decodeBytes = { base32: decodeBase32, base64: decodeBase64, base32768 }[encoding];
    const encryptDirs = settings.directoryNameEncryption !== false && encryption !== "off";

    let suffix = settings.suffix == null || settings.suffix === "" ? ".bin" : String(settings.suffix);
    if (suffix.toLowerCase() === "none") suffix = "";
    else if (!suffix.startsWith(".")) suffix = "." + suffix;

    // decryptSegment turns one encrypted part of a path back into its
    // name, or returns null if these keys do not open it.
    function decryptSegment(text) {
      if (text === "") return "";
      if (encryption === "obfuscate") return deobfuscate(text, keySum);
      const raw = decodeBytes(text);
      if (!raw || raw.length === 0 || raw.length % NAME_BLOCK !== 0 || raw.length > MAX_NAME_BYTES) return null;
      const plain = pkcs7Unpad(emeDecrypt(aes, keys.nameTweak, raw));
      if (!plain) return null;
      let name;
      try {
        name = utf8Strict.decode(plain);
      } catch {
        return null;
      }
      // A name with a "/" or a zero byte was never a file name: these keys
      // only seem to open it (a wrong key passes the padding check about
      // once in 256 names).
      return /[\u0000/]/.test(name) ? null : name;
    }

    return {
      settings: { filenameEncryption: encryption, filenameEncoding: encoding, directoryNameEncryption: encryptDirs, suffix },

      // fileName returns the real name of a file, null if it is not a
      // file of this vault (or the keys are wrong).
      fileName(encrypted) {
        if (encryption === "off") {
          if (encrypted.length <= suffix.length || !encrypted.endsWith(suffix)) return null;
          return encrypted.slice(0, encrypted.length - suffix.length);
        }
        const name = decryptSegment(encrypted);
        return name === "" ? null : name;
      },

      // dirName returns the real name of a folder.
      dirName(encrypted) {
        if (!encryptDirs) return encrypted;
        const name = decryptSegment(encrypted);
        return name === "" ? null : name;
      },

      // namesProveKeys: with standard encryption a name that opens proves
      // the keys. Obfuscated and plain names come out of any keys; only
      // the contents prove them then.
      namesProveKeys: encryption === "standard",

      // decryptFile reads the encrypted file source and hands its
      // contents to sink piece by piece.
      //   source: { size, read(offset, length) -> Promise<Uint8Array> }
      //   sink:   async (Uint8Array) => void
      //   options.onProgress(bytesOfTheEncryptedFileDone)
      //   options.limit: stop after this many bytes of content (to test keys)
      //   options.signal: an AbortSignal to stop with
      // It returns the number of bytes handed on, and throws a CryptError
      // if the file cannot be opened.
      async decryptFile(source, sink, options = {}) {
        if (source.size < HEADER_SIZE) {
          throw new CryptError("format", "the file is too short to be an encrypted file");
        }
        const header = await source.read(0, HEADER_SIZE);
        if (header.length < HEADER_SIZE || FILE_MAGIC.some((byte, i) => header[i] !== byte)) {
          throw new CryptError("format", "this is not a file encrypted by rclone");
        }
        const nonce = header.slice(FILE_MAGIC.length, HEADER_SIZE);

        const batch = 32 * BLOCK_SIZE; // about 2 MB per read
        let offset = HEADER_SIZE;
        let written = 0;
        while (offset < source.size) {
          if (options.signal && options.signal.aborted) throw new DOMException("stopped", "AbortError");
          const want = Math.min(batch, source.size - offset);
          const chunk = await source.read(offset, want);
          if (chunk.length !== want) throw new CryptError("damaged", "the file could not be read to its end");
          for (let at = 0; at < chunk.length; at += BLOCK_SIZE) {
            const box = chunk.subarray(at, Math.min(at + BLOCK_SIZE, chunk.length));
            if (box.length <= BLOCK_OVERHEAD) throw new CryptError("damaged", "the file is cut off");
            const plain = nacl.secretbox.open(box, nonce, keys.dataKey);
            if (!plain) {
              // The first block failing means wrong keys; a later one, a
              // damaged file.
              throw offset === HEADER_SIZE && at === 0
                ? new CryptError("keys", "these keys do not open the file")
                : new CryptError("damaged", "a part of the file is damaged");
            }
            incrementNonce(nonce);
            if (options.limit != null && written + plain.length >= options.limit) {
              await sink(plain.subarray(0, options.limit - written));
              return options.limit;
            }
            await sink(plain);
            written += plain.length;
          }
          offset += want;
          if (options.onProgress) options.onProgress(offset);
        }
        return written;
      },
    };
  }

  // The nonce is a number of 24 bytes, lowest byte first.
  function incrementNonce(nonce) {
    for (let i = 0; i < nonce.length; i++) {
      nonce[i] = (nonce[i] + 1) & 0xff;
      if (nonce[i] !== 0) return;
    }
  }

  // decryptedSize returns the size of the contents of an encrypted file of
  // the given size, -1 if no encrypted file has that size.
  function decryptedSize(size) {
    const body = size - HEADER_SIZE;
    if (body < 0) return -1;
    const blocks = Math.floor(body / BLOCK_SIZE);
    const rest = body % BLOCK_SIZE;
    if (rest === 0) return blocks * BLOCK_DATA_SIZE;
    if (rest <= BLOCK_OVERHEAD) return -1;
    return blocks * BLOCK_DATA_SIZE + rest - BLOCK_OVERHEAD;
  }

  return { open, decryptedSize, CryptError, HEADER_SIZE, BLOCK_OVERHEAD };
})();

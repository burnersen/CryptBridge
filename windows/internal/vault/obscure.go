// CryptBridge (https://github.com/burnersen/CryptBridge)
// Copyright (C) 2026 burnersen
// SPDX-License-Identifier: GPL-3.0-only

package vault

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/base64"
	"fmt"
	"regexp"
)

// obscureKey is the fixed key rclone "obscures" passwords with in its
// configuration (fs/config/obscure, unchanged since rclone 1.36). It is no
// secret and protects nothing: obscuring only keeps a password from being
// read at a glance.
var obscureKey = []byte{
	0x9c, 0x93, 0x5b, 0x48, 0x73, 0x0a, 0x55, 0x4d,
	0x6b, 0xfd, 0x7c, 0x63, 0xc8, 0x86, 0xa9, 0x2b,
	0xd3, 0x90, 0x19, 0x8e, 0xb8, 0x12, 0x8a, 0xfb,
	0xf4, 0xde, 0x16, 0x2b, 0x8b, 0x95, 0xf6, 0x38,
}

// Obscure writes a password the way rclone keeps it in its configuration:
// AES-CTR with rclone's fixed key and a random start value, as Base64 for
// URLs. The result is made of letters, digits, "-" and "_" only, so every
// command line passes it on unchanged, whatever the password contains.
// "rclone reveal" turns it back (the tests check that).
//
// The emergency sheet uses it for passwords with characters that a command
// line would change (quotes, $, %, ...): typed as they are, such a password
// would open nothing, and rclone would not even say so.
func Obscure(password string) (string, error) {
	block, err := aes.NewCipher(obscureKey)
	if err != nil {
		return "", err
	}
	out := make([]byte, aes.BlockSize+len(password))
	iv := out[:aes.BlockSize]
	if _, err := rand.Read(iv); err != nil {
		return "", fmt.Errorf("obscure the password: %w", err)
	}
	cipher.NewCTR(block, iv).XORKeyStream(out[aes.BlockSize:], []byte(password))
	return base64.RawURLEncoding.EncodeToString(out), nil
}

// commandLinePlain matches texts that every command line (the Windows
// command prompt, PowerShell, a Linux or Mac shell) passes on unchanged
// inside double quotes.
var commandLinePlain = regexp.MustCompile(`^[A-Za-z0-9 ._+@:,/=#~\-]*$`)

// CommandLineSafe reports whether a text can be put into a command inside
// double quotes as it is. The passwords CryptBridge makes up always can.
func CommandLineSafe(text string) bool {
	return commandLinePlain.MatchString(text)
}

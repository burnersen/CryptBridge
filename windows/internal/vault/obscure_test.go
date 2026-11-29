// CryptBridge (https://github.com/burnersen/CryptBridge)
// Copyright (C) 2026 burnersen
// SPDX-License-Identifier: GPL-3.0-only

package vault

import (
	"os/exec"
	"regexp"
	"strings"
	"testing"

	"github.com/burnersen/CryptBridge/windows/internal/testrclone"
)

// awkwardPasswords are passwords a command line would change.
var awkwardPasswords = []string{
	"a",
	`quote " in the middle`,
	"$HOME and %PATH% and `backticks`",
	`it's \ back^slash & more | < > !`,
	"Umlaute äöü ß and 日本語",
	strings.Repeat("long ", 60),
}

func TestObscureIsCommandLineSafe(t *testing.T) {
	plain := regexp.MustCompile(`^[A-Za-z0-9_-]+$`)
	for _, password := range awkwardPasswords {
		got, err := Obscure(password)
		if err != nil {
			t.Fatal(err)
		}
		if !plain.MatchString(got) || !CommandLineSafe(got) {
			t.Errorf("Obscure(%q) = %q: not safe for a command line", password, got)
		}
		again, _ := Obscure(password)
		if again == got {
			t.Errorf("Obscure(%q) gave the same text twice", password)
		}
	}
}

// rclone itself must read what Obscure wrote: the emergency sheet relies on it.
func TestRcloneRevealsWhatObscureWrote(t *testing.T) {
	exe := testrclone.Path(t)
	for _, password := range awkwardPasswords {
		obscured, err := Obscure(password)
		if err != nil {
			t.Fatal(err)
		}
		// "--": the obscured text may start with a "-", which rclone would
		// otherwise read as an option. (On the sheet it stands behind
		// "password=", where that cannot happen.)
		out, err := exec.Command(exe, "reveal", "--", obscured).Output()
		if err != nil {
			t.Fatalf("rclone reveal %q: %v", obscured, err)
		}
		if got := strings.TrimRight(string(out), "\r\n"); got != password {
			t.Errorf("rclone reveals %q, want %q", got, password)
		}
	}
}

func TestCommandLineSafe(t *testing.T) {
	for _, text := range []string{"", "K7mQ2xYzAbCdEfGh", "My Vault/Films 2026", "a-b_c.d+e@f:g,h=i#j~k"} {
		if !CommandLineSafe(text) {
			t.Errorf("%q should be safe", text)
		}
	}
	for _, text := range []string{`a"b`, "a$b", "a%b", "a`b", "a'b", `a\b`, "a!b", "a^b", "a&b", "a|b", "a<b", "a>b", "ä", "a\tb", "a;b", "a(b", "a*b"} {
		if CommandLineSafe(text) {
			t.Errorf("%q should not be safe", text)
		}
	}
}

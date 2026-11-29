// CryptBridge (https://github.com/burnersen/CryptBridge)
// Copyright (C) 2026 burnersen
// SPDX-License-Identifier: GPL-3.0-only

package prereq

import (
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"
)

// fakeRcloneEnv makes the test binary act as a fake rclone.exe: copied into
// a folder, it answers "version" with the version in version.txt next to
// it, and otherwise just keeps running for a while. Every start leaves the
// file ranMark next to it, so a test can tell that a file was never run.
const fakeRcloneEnv = "CRYPTBRIDGE_FAKE_RCLONE"

func TestMain(m *testing.M) {
	if os.Getenv(fakeRcloneEnv) == "1" {
		fakeRclone()
		return
	}
	os.Exit(m.Run())
}

// ranMark is the file a fake rclone leaves next to itself when it starts.
const ranMark = "ran.txt"

func fakeRclone() {
	self, err := os.Executable()
	if err != nil {
		os.Exit(2)
	}
	_ = os.WriteFile(filepath.Join(filepath.Dir(self), ranMark), []byte("started"), 0o600)
	if len(os.Args) > 1 && os.Args[1] == "version" {
		version, err := os.ReadFile(filepath.Join(filepath.Dir(self), "version.txt"))
		if err != nil {
			os.Exit(2)
		}
		fmt.Printf("rclone v%s\n- os/version: fake\n", strings.TrimSpace(string(version)))
		os.Exit(0)
	}
	time.Sleep(time.Minute)
	os.Exit(0)
}

// putFakeRclone copies the test binary as dir\rclone.exe, answering version.
func putFakeRclone(t *testing.T, dir, version string) string {
	t.Helper()
	self, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(dir, 0o700); err != nil {
		t.Fatal(err)
	}
	target := filepath.Join(dir, "rclone.exe")
	copyFile(t, self, target)
	if err := os.Chmod(target, 0o755); err != nil { // Windows needs none of this
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "version.txt"), []byte(version), 0o600); err != nil {
		t.Fatal(err)
	}
	return target
}

func copyFile(t *testing.T, from, to string) {
	t.Helper()
	src, err := os.Open(from)
	if err != nil {
		t.Fatal(err)
	}
	defer src.Close()
	dst, err := os.Create(to)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := io.Copy(dst, src); err != nil {
		dst.Close()
		t.Fatal(err)
	}
	if err := dst.Close(); err != nil {
		t.Fatal(err)
	}
}

// putOtherRclone puts a program into dir\rclone.exe that would answer with
// the pinned version, but is not the pinned file: the fake with one more
// byte at its end.
func putOtherRclone(t *testing.T, dir string) string {
	t.Helper()
	target := putFakeRclone(t, dir, RcloneVersion)
	file, err := os.OpenFile(target, os.O_APPEND|os.O_WRONLY, 0)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := file.Write([]byte{0}); err != nil {
		file.Close()
		t.Fatal(err)
	}
	if err := file.Close(); err != nil {
		t.Fatal(err)
	}
	return target
}

// pinFakeRclone makes the fake rclone the one file that counts as the
// official rclone.exe for the time of the test.
func pinFakeRclone(t *testing.T) {
	t.Helper()
	self, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	sum, err := fileSHA256(self)
	if err != nil {
		t.Fatal(err)
	}
	platform := "windows-" + runtime.GOARCH
	before, had := rcloneExeSHA256[platform]
	rcloneExeSHA256[platform] = sum
	t.Cleanup(func() {
		if had {
			rcloneExeSHA256[platform] = before
		} else {
			delete(rcloneExeSHA256, platform)
		}
	})
}

// neverRan fails the test if the fake rclone in dir was started.
func neverRan(t *testing.T, dir string) {
	t.Helper()
	if _, err := os.Stat(filepath.Join(dir, ranMark)); err == nil {
		t.Fatalf("the rclone.exe in %s was started although it is not the pinned file", dir)
	}
}

func TestFindRcloneTakesOnlyThePinnedFile(t *testing.T) {
	t.Setenv(fakeRcloneEnv, "1")
	pinFakeRclone(t)
	root := t.TempDir()
	emptyBin := filepath.Join(root, "empty-bin")

	t.Run("another program on the PATH is never started", func(t *testing.T) {
		onPath := filepath.Join(root, "path-other")
		other := putOtherRclone(t, onPath)
		t.Setenv("PATH", onPath)
		_, err := FindRclone(emptyBin)
		if !errors.Is(err, ErrRcloneNotFound) || !strings.Contains(strings.ToLower(err.Error()), strings.ToLower(other)) {
			t.Fatalf("got %v, want ErrRcloneNotFound naming %s", err, other)
		}
		neverRan(t, onPath)
	})

	t.Run("pinned file on the PATH", func(t *testing.T) {
		onPath := filepath.Join(root, "path-pinned")
		want := putFakeRclone(t, onPath, RcloneVersion)
		t.Setenv("PATH", onPath)
		got, err := FindRclone(emptyBin)
		if err != nil || !strings.EqualFold(got.Path, want) || got.Version != RcloneVersion {
			t.Fatalf("got %+v, %v; want %s", got, err, want)
		}
	})

	t.Run("pinned file in the own folder", func(t *testing.T) {
		bin := filepath.Join(root, "bin-pinned")
		want := putFakeRclone(t, bin, RcloneVersion)
		t.Setenv("PATH", filepath.Join(root, "nothing-here"))
		got, err := FindRclone(bin)
		if err != nil || got.Path != want {
			t.Fatalf("got %+v, %v; want %s", got, err, want)
		}
	})

	t.Run("another program in the own folder wins over the PATH and is never started", func(t *testing.T) {
		bin := filepath.Join(root, "bin-other")
		putOtherRclone(t, bin)
		onPath := filepath.Join(root, "path-pinned-2")
		putFakeRclone(t, onPath, RcloneVersion)
		t.Setenv("PATH", onPath)
		_, err := FindRclone(bin)
		if !errors.Is(err, ErrRcloneOutdated) {
			t.Fatalf("got %v, want ErrRcloneOutdated", err)
		}
		neverRan(t, bin)
	})

	t.Run("pinned file that reports another version", func(t *testing.T) {
		bin := filepath.Join(root, "bin-odd")
		putFakeRclone(t, bin, "1.75.1")
		_, err := FindRclone(bin)
		if !errors.Is(err, ErrRcloneOutdated) || !strings.Contains(err.Error(), "1.75.1") {
			t.Fatalf("got %v, want ErrRcloneOutdated naming 1.75.1", err)
		}
	})

	t.Run("broken rclone in the own folder", func(t *testing.T) {
		bin := filepath.Join(root, "bin-broken")
		if err := os.MkdirAll(bin, 0o700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(bin, "rclone.exe"), []byte("not a program"), 0o755); err != nil {
			t.Fatal(err)
		}
		_, err := FindRclone(bin)
		if !errors.Is(err, ErrRcloneOutdated) {
			t.Fatalf("got %v, want ErrRcloneOutdated", err)
		}
	})
}

func TestVerifyRclone(t *testing.T) {
	t.Setenv(fakeRcloneEnv, "1")
	pinFakeRclone(t)
	root := t.TempDir()
	if err := VerifyRclone(putFakeRclone(t, filepath.Join(root, "pinned"), RcloneVersion)); err != nil {
		t.Fatalf("the pinned file was refused: %v", err)
	}
	if err := VerifyRclone(putOtherRclone(t, filepath.Join(root, "other"))); err == nil {
		t.Fatal("another file was accepted")
	}
	if err := VerifyRclone(filepath.Join(root, "missing", "rclone.exe")); err == nil {
		t.Fatal("a missing file was accepted")
	}
	neverRan(t, filepath.Join(root, "pinned"))
	neverRan(t, filepath.Join(root, "other"))
}

func TestFindRcloneOnThisMachine(t *testing.T) {
	found, err := FindRclone(t.TempDir())
	if err != nil {
		t.Skipf("no rclone %s here: %v", RcloneVersion, err)
	}
	if found.Version != RcloneVersion {
		t.Fatalf("accepted another rclone %+v", found)
	}
	t.Logf("found %+v", found)
}

func TestWinFspOnThisMachine(t *testing.T) {
	dir, ok := WinFspInstalled()
	t.Logf("WinFsp installed=%v dir=%q", ok, dir)
}

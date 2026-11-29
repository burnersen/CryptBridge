// CryptBridge (https://github.com/burnersen/CryptBridge)
// Copyright (C) 2026 burnersen
// SPDX-License-Identifier: GPL-3.0-only

package engine

import (
	"context"
	"errors"
	"sync/atomic"
	"testing"
	"time"

	"github.com/burnersen/CryptBridge/windows/internal/settings"
	"github.com/burnersen/CryptBridge/windows/internal/update"
	"github.com/burnersen/CryptBridge/windows/internal/vault"
)

// fakeLatest replaces the question to GitHub for one test and counts how
// often it was asked.
func fakeLatest(t *testing.T, version string, err error) *atomic.Int32 {
	t.Helper()
	asked := new(atomic.Int32)
	before := latestRelease
	latestRelease = func(context.Context, string) (update.Release, error) {
		asked.Add(1)
		return update.Release{Version: version, URL: "https://github.com/burnersen/CryptBridge/releases/tag/v" + version}, err
	}
	t.Cleanup(func() { latestRelease = before })
	return asked
}

// updateEngine returns an engine of the given version whose next look for
// an update is due now.
func updateEngine(t *testing.T, version, answer string) *Engine {
	t.Helper()
	e := New(testPaths(t.TempDir()), version)
	e.settings = settings.Defaults(e.paths.CacheDir)
	e.settings.UpdateCheck = answer
	e.updates.nextAt = time.Now().Add(-time.Second)
	return e
}

func TestUpdateCheckOnlyWhenTheUserSaidYes(t *testing.T) {
	ctx := context.Background()

	t.Run("not asked yet", func(t *testing.T) {
		asked := fakeLatest(t, "9.9.9", nil)
		e := updateEngine(t, "0.13.2", "")
		e.watchForUpdate(ctx)
		time.Sleep(300 * time.Millisecond)
		if asked.Load() != 0 || e.Snapshot().Update != nil {
			t.Fatalf("GitHub was asked %d time(s) although the user never said yes", asked.Load())
		}
	})

	t.Run("the user said no", func(t *testing.T) {
		asked := fakeLatest(t, "9.9.9", nil)
		e := updateEngine(t, "0.13.2", settings.UpdateCheckOff)
		e.watchForUpdate(ctx)
		time.Sleep(300 * time.Millisecond)
		if asked.Load() != 0 {
			t.Fatalf("GitHub was asked %d time(s) although the user said no", asked.Load())
		}
	})

	t.Run("a build that is no release never asks", func(t *testing.T) {
		asked := fakeLatest(t, "9.9.9", nil)
		e := updateEngine(t, "dev", settings.UpdateCheckOn)
		e.watchForUpdate(ctx)
		time.Sleep(300 * time.Millisecond)
		if asked.Load() != 0 {
			t.Fatalf("GitHub was asked %d time(s) by a build without a version", asked.Load())
		}
	})

	t.Run("a newer version is shown, once a day", func(t *testing.T) {
		asked := fakeLatest(t, "0.14.0", nil)
		e := updateEngine(t, "0.13.2", settings.UpdateCheckOn)
		e.watchForUpdate(ctx)
		waitFor(t, "the note about the newer version", 5*time.Second, func() bool { return e.Snapshot().Update != nil })
		if got := e.Snapshot().Update; got.Version != "0.14.0" {
			t.Fatalf("update %+v", got)
		}
		for range 5 {
			e.watchForUpdate(ctx)
		}
		time.Sleep(300 * time.Millisecond)
		if asked.Load() != 1 {
			t.Fatalf("GitHub was asked %d times within moments, want once", asked.Load())
		}
	})

	t.Run("the same or an older version is no update", func(t *testing.T) {
		for _, latest := range []string{"0.13.2", "0.13.1"} {
			asked := fakeLatest(t, latest, nil)
			e := updateEngine(t, "0.13.2", settings.UpdateCheckOn)
			e.watchForUpdate(ctx)
			waitFor(t, "the answer", 5*time.Second, func() bool { return asked.Load() == 1 })
			time.Sleep(100 * time.Millisecond)
			if got := e.Snapshot().Update; got != nil {
				t.Fatalf("latest %s: update %+v, want none", latest, got)
			}
		}
	})

	t.Run("no answer: quiet, and tried again later", func(t *testing.T) {
		asked := fakeLatest(t, "", errors.New("no internet"))
		e := updateEngine(t, "0.13.2", settings.UpdateCheckOn)
		e.watchForUpdate(ctx)
		waitFor(t, "the failed look", 5*time.Second, func() bool { return asked.Load() == 1 })
		time.Sleep(100 * time.Millisecond)
		e.mu.Lock()
		next, found, phase := e.updates.nextAt, e.updates.found, e.phase
		e.mu.Unlock()
		if found != nil || phase == PhaseError || time.Until(next) < updateRetryAfter/2 {
			t.Fatalf("found %+v, phase %q, next look in %s", found, phase, time.Until(next))
		}
	})
}

func TestSetUpdateCheckIsStored(t *testing.T) {
	fakeLatest(t, "0.14.0", nil)
	e := updateEngine(t, "0.13.2", "")
	if err := e.SetUpdateCheck(true); err != nil {
		t.Fatal(err)
	}
	stored, err := settings.Load(e.paths.SettingsFile, e.paths.CacheDir)
	if err != nil || stored.UpdateCheck != settings.UpdateCheckOn {
		t.Fatalf("stored %q, %v", stored.UpdateCheck, err)
	}
	e.watchForUpdate(context.Background())
	waitFor(t, "the note about the newer version", 5*time.Second, func() bool { return e.Snapshot().Update != nil })

	if err := e.SetUpdateCheck(false); err != nil {
		t.Fatal(err)
	}
	if snap := e.Snapshot(); snap.Update != nil || snap.UpdateCheck != settings.UpdateCheckOff {
		t.Fatalf("after turning it off: update %+v, answer %q", snap.Update, snap.UpdateCheck)
	}
}

func TestSheetIsTestedAndConfirmed(t *testing.T) {
	e := New(testPaths(t.TempDir()), "test")
	e.settings = settings.Defaults(e.paths.CacheDir)
	cfg := vault.NewDefault(`E:\Vault`)
	cfg.Password, cfg.Password2 = "Right-Password 1", "the salt"
	e.settings.Vaults = []settings.Vault{{ID: "v1", Name: "Films", Kind: settings.KindLocal, Letter: "Z", Config: cfg}}

	check := func(password, salt string, wantPassword, wantSalt, wantConfirmed bool) {
		t.Helper()
		got, err := e.TestSheet("v1", password, salt)
		if err != nil {
			t.Fatal(err)
		}
		if got.PasswordFits != wantPassword || got.SaltFits != wantSalt {
			t.Fatalf("TestSheet(%q, %q) = %+v, want password %v, salt %v", password, salt, got, wantPassword, wantSalt)
		}
		if confirmed := vaultOf(e, "v1").SheetConfirmed; confirmed != wantConfirmed {
			t.Fatalf("after TestSheet(%q, %q): confirmed %v, want %v", password, salt, confirmed, wantConfirmed)
		}
	}
	check("right-password 1", "the salt", false, true, false) // case counts
	check("Right-Password 1", "", true, false, false)
	check("Right-Password 1", "the salt ", true, true, true) // a space picked up while typing is forgiven
	if _, err := e.TestSheet("v1", "", "the salt"); err == nil {
		t.Fatal("an empty password was accepted as a test")
	}
	if _, err := e.TestSheet("nope", "x", ""); err == nil {
		t.Fatal("an unknown vault was accepted")
	}

	stored, err := settings.Load(e.paths.SettingsFile, e.paths.CacheDir)
	if err != nil || len(stored.Vaults) != 1 || !stored.Vaults[0].SheetConfirmed {
		t.Fatalf("stored %+v, %v; want the confirmation kept", stored.Vaults, err)
	}
}

func TestConfirmSheet(t *testing.T) {
	e := New(testPaths(t.TempDir()), "test")
	e.settings = settings.Defaults(e.paths.CacheDir)
	cfg := vault.NewDefault(`E:\Vault`)
	cfg.Password = "pw"
	e.settings.Vaults = []settings.Vault{{ID: "v1", Name: "Films", Kind: settings.KindLocal, Letter: "Z", Config: cfg}}
	if vaultOf(e, "v1").SheetConfirmed {
		t.Fatal("a new vault counts as confirmed")
	}
	if err := e.ConfirmSheet("v1"); err != nil {
		t.Fatal(err)
	}
	if !vaultOf(e, "v1").SheetConfirmed {
		t.Fatal("not confirmed after ConfirmSheet")
	}
	if err := e.ConfirmSheet("nope"); err == nil {
		t.Fatal("an unknown vault was accepted")
	}
}

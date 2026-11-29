// CryptBridge (https://github.com/burnersen/CryptBridge)
// Copyright (C) 2026 burnersen
// SPDX-License-Identifier: GPL-3.0-only

package engine

import (
	"context"
	"crypto/subtle"
	"errors"
	"strings"
	"time"

	"github.com/burnersen/CryptBridge/windows/internal/settings"
	"github.com/burnersen/CryptBridge/windows/internal/update"
)

// The look for a newer CryptBridge (see package update). It happens only if
// the user said yes to it, never for builds without a release version, and
// it only ever shows a note: nothing is downloaded or installed.

const (
	// updateFirstAfter: the first look waits a moment after the start, so
	// that it does not get in the way of the drives connecting.
	updateFirstAfter = 30 * time.Second

	// updateEvery is how often GitHub is asked.
	updateEvery = 24 * time.Hour

	// updateRetryAfter: after a look that failed (no internet, GitHub down).
	updateRetryAfter = time.Hour
)

// latestRelease asks for the latest release; tests put their own in.
var latestRelease = func(ctx context.Context, current string) (update.Release, error) {
	return update.Latest(ctx, update.LatestURL, current)
}

// updateWatch is what the engine knows about newer versions, guarded by mu.
type updateWatch struct {
	found   *update.Release // a newer release; nil: none known
	nextAt  time.Time       // when to look next; zero: not planned yet
	looking bool            // a look is on its way
}

// watchForUpdate starts a look when one is due. The monitor calls it every
// round; it returns at once.
func (e *Engine) watchForUpdate(ctx context.Context) {
	if !update.Released(e.version) {
		return
	}
	e.mu.Lock()
	wanted := e.settings.UpdateCheck == settings.UpdateCheckOn
	watch := &e.updates
	if !wanted || watch.looking {
		e.mu.Unlock()
		return
	}
	if watch.nextAt.IsZero() {
		watch.nextAt = time.Now().Add(updateFirstAfter)
	}
	if time.Now().Before(watch.nextAt) {
		e.mu.Unlock()
		return
	}
	watch.looking = true
	e.mu.Unlock()

	go func() {
		release, err := latestRelease(ctx, e.version)
		e.mu.Lock()
		watch := &e.updates
		watch.looking = false
		before := watch.found
		switch {
		case err != nil:
			watch.nextAt = time.Now().Add(updateRetryAfter)
		case update.Newer(release.Version, e.version):
			watch.found, watch.nextAt = &release, time.Now().Add(updateEvery)
		default:
			watch.found, watch.nextAt = nil, time.Now().Add(updateEvery)
		}
		// Turned off while the look was on its way: forget the answer.
		if e.settings.UpdateCheck != settings.UpdateCheckOn {
			watch.found = nil
		}
		changed := (before == nil) != (watch.found == nil) ||
			(before != nil && watch.found != nil && before.Version != watch.found.Version)
		e.mu.Unlock()
		if changed {
			e.publish()
		}
	}()
}

// SetUpdateCheck stores the user's answer to "May CryptBridge look for new
// versions?". With yes, the first look follows within moments.
func (e *Engine) SetUpdateCheck(enabled bool) error {
	e.actionMu.Lock()
	defer e.actionMu.Unlock()
	if e.isLocked() {
		return errLocked
	}
	updated := e.currentSettings()
	updated.UpdateCheck = settings.UpdateCheckOff
	if enabled {
		updated.UpdateCheck = settings.UpdateCheckOn
	}
	if err := e.saveSettings(updated); err != nil {
		return err
	}
	e.mu.Lock()
	e.settings = updated
	e.updates.nextAt = time.Now() // look right away, or not at all
	if !enabled {
		e.updates.found = nil
	}
	e.mu.Unlock()
	e.publish()
	return nil
}

// ---------- the emergency sheet ----------

// SheetTest tells whether the keys typed from an emergency sheet are the
// keys of the vault.
type SheetTest struct {
	PasswordFits bool `json:"passwordFits"`
	SaltFits     bool `json:"saltFits"`
}

// ConfirmSheet remembers that the user has printed the emergency sheet of a
// vault or written its keys down, so that the reminder ends.
func (e *Engine) ConfirmSheet(id string) error {
	e.actionMu.Lock()
	defer e.actionMu.Unlock()
	return e.confirmSheetLocked(id)
}

func (e *Engine) confirmSheetLocked(id string) error {
	if e.isLocked() {
		return errLocked
	}
	updated := e.currentSettings()
	for i := range updated.Vaults {
		if updated.Vaults[i].ID != id {
			continue
		}
		if updated.Vaults[i].SheetConfirmed {
			return nil
		}
		updated.Vaults[i].SheetConfirmed = true
		if err := e.saveSettings(updated); err != nil {
			return err
		}
		e.mu.Lock()
		e.settings = updated
		e.mu.Unlock()
		e.publish()
		return nil
	}
	return errUnknownVault
}

// TestSheet compares a password and a salt typed from a printed emergency
// sheet with the keys of the vault: a sheet with a typing or printing
// mistake is found now, not on the day it is needed. Nothing is shown of the
// real keys but whether each of the two fits. If both fit, the sheet counts
// as confirmed.
func (e *Engine) TestSheet(id, password, salt string) (SheetTest, error) {
	e.actionMu.Lock()
	defer e.actionMu.Unlock()
	v, err := e.VaultSecrets(id)
	if err != nil {
		return SheetTest{}, err
	}
	if password == "" {
		return SheetTest{}, errors.New("type the password from your emergency sheet")
	}
	result := SheetTest{
		PasswordFits: sameSecret(password, v.Config.Password),
		SaltFits:     sameSecret(salt, v.Config.Password2),
	}
	if result.PasswordFits && result.SaltFits {
		if err := e.confirmSheetLocked(id); err != nil {
			return result, err
		}
	}
	return result, nil
}

// sameSecret compares what the user typed with a key, without giving away
// through the time it takes how much of it was right. Spaces around the
// typed text are forgiven if the key itself has none: they come along
// easily and are not on the sheet.
func sameSecret(typed, key string) bool {
	if subtle.ConstantTimeCompare([]byte(typed), []byte(key)) == 1 {
		return true
	}
	trimmed := strings.TrimSpace(typed)
	return trimmed != typed && key == strings.TrimSpace(key) &&
		subtle.ConstantTimeCompare([]byte(trimmed), []byte(key)) == 1
}

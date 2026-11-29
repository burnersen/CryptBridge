// CryptBridge (https://github.com/burnersen/CryptBridge)
// Copyright (C) 2026 burnersen
// SPDX-License-Identifier: GPL-3.0-only

package engine

import (
	"context"
	"errors"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/burnersen/CryptBridge/windows/internal/lan"
	"github.com/burnersen/CryptBridge/windows/internal/settings"
)

// fakeNetworks is what Windows "answers" in the tests of this package. The
// machine that runs the tests may sit in a network Windows counts as public
// (a build server does), and the LAN access would pause there.
var fakeNetworks = struct {
	sync.Mutex
	list  []lan.Network
	err   error
	asked int
}{list: []lan.Network{{Name: "Test home", Adapter: "Ethernet", Category: lan.CategoryPrivate}}}

func init() {
	probeNetworks = func(context.Context) ([]lan.Network, error) {
		fakeNetworks.Lock()
		defer fakeNetworks.Unlock()
		fakeNetworks.asked++
		return fakeNetworks.list, fakeNetworks.err
	}
}

// setNetworks changes what Windows answers and puts the home network back
// when the test ends.
func setNetworks(t *testing.T, err error, list ...lan.Network) {
	t.Helper()
	fakeNetworks.Lock()
	beforeList, beforeErr := fakeNetworks.list, fakeNetworks.err
	fakeNetworks.list, fakeNetworks.err = list, err
	fakeNetworks.Unlock()
	t.Cleanup(func() {
		fakeNetworks.Lock()
		fakeNetworks.list, fakeNetworks.err = beforeList, beforeErr
		fakeNetworks.Unlock()
	})
}

// lanEngine returns an engine without rclone whose streaming access is on.
func lanEngine(t *testing.T) *Engine {
	t.Helper()
	e := New(testPaths(t.TempDir()), "test")
	e.settings = settings.Defaults(e.paths.CacheDir)
	e.settings.LAN.Streaming.Enabled = true
	e.settings.LAN.Streaming.Password = "k7qm-4xpa-r2tn-w9hc"
	return e
}

func syncLAN(e *Engine) {
	e.actionMu.Lock()
	defer e.actionMu.Unlock()
	e.syncLANLocked(context.Background(), "")
}

func TestLANPausesInAPublicNetwork(t *testing.T) {
	cafe := lan.Network{Name: "Cafe WiFi", Adapter: "Wi-Fi", Category: lan.CategoryPublic}
	home := lan.Network{Name: "Home", Adapter: "Wi-Fi", Category: lan.CategoryPrivate}

	t.Run("public network only", func(t *testing.T) {
		setNetworks(t, nil, cafe)
		e := lanEngine(t)
		syncLAN(e)
		status := e.Snapshot().LAN.Streaming
		if !strings.Contains(status.Problem, "public") || !strings.Contains(status.Problem, "Cafe WiFi") || status.Running {
			t.Fatalf("status %+v; want it paused, naming the public network", status)
		}
		if wishes := wishesOf(e); wishes[roleStreaming].want {
			t.Fatal("a server is wanted in a public network")
		}
	})

	t.Run("home network", func(t *testing.T) {
		setNetworks(t, nil, home)
		e := lanEngine(t)
		syncLAN(e)
		if problem := e.Snapshot().LAN.Streaming.Problem; problem != "" {
			t.Fatalf("problem %q in a home network", problem)
		}
	})

	t.Run("home and public at once", func(t *testing.T) {
		setNetworks(t, nil, home, cafe)
		e := lanEngine(t)
		syncLAN(e)
		if problem := e.Snapshot().LAN.Streaming.Problem; problem != "" {
			t.Fatalf("problem %q although a home network is connected", problem)
		}
	})

	t.Run("Windows cannot be asked: as before", func(t *testing.T) {
		setNetworks(t, errors.New("PowerShell is not there"))
		e := lanEngine(t)
		syncLAN(e)
		if problem := e.Snapshot().LAN.Streaming.Problem; problem != "" {
			t.Fatalf("problem %q; the access must run as it always did", problem)
		}
	})

	t.Run("comes back after the network was marked private", func(t *testing.T) {
		setNetworks(t, nil, cafe)
		e := lanEngine(t)
		syncLAN(e)
		if problem := e.Snapshot().LAN.Streaming.Problem; !strings.Contains(problem, "public") {
			t.Fatalf("problem %q; want it paused first", problem)
		}
		setNetworks(t, nil, home)
		// The next look is due lanRetryAfter after the last one.
		e.mu.Lock()
		e.net.askedAt = time.Now().Add(-2 * lanRetryAfter)
		e.mu.Unlock()
		syncLAN(e)
		waitFor(t, "the end of the pause", 10*time.Second, func() bool {
			return e.Snapshot().LAN.Streaming.Problem == ""
		})
	})

	t.Run("LAN access off: Windows is not asked", func(t *testing.T) {
		setNetworks(t, nil, cafe)
		e := lanEngine(t)
		e.settings.LAN.Streaming.Enabled = false
		fakeNetworks.Lock()
		before := fakeNetworks.asked
		fakeNetworks.Unlock()
		syncLAN(e)
		fakeNetworks.Lock()
		asked := fakeNetworks.asked - before
		fakeNetworks.Unlock()
		if asked != 0 {
			t.Fatalf("Windows was asked %d time(s) although no LAN access is on", asked)
		}
	})
}

// wishesOf returns the servers the engine wants now.
func wishesOf(e *Engine) [roleCount]lanWish {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.lanWishesLocked("")
}

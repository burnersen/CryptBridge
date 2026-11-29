// CryptBridge (https://github.com/burnersen/CryptBridge)
// Copyright (C) 2026 burnersen
// SPDX-License-Identifier: GPL-3.0-only

package update

import (
	"context"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
)

func TestNewer(t *testing.T) {
	cases := []struct {
		latest, current string
		want            bool
	}{
		{"0.14.0", "0.13.2", true},
		{"0.13.3", "0.13.2", true},
		{"1.0.0", "0.99.99", true},
		{"0.13.10", "0.13.9", true}, // numbers, not letters
		{"0.13.2", "0.13.2", false},
		{"0.13.1", "0.13.2", false},
		{"0.9.0", "0.13.2", false},
		{"0.14.0", "dev", false},
		{"dev", "0.13.2", false},
		{"0.14.0-beta", "0.13.2", false},
		{"", "0.13.2", false},
	}
	for _, c := range cases {
		if got := Newer(c.latest, c.current); got != c.want {
			t.Errorf("Newer(%q, %q) = %v, want %v", c.latest, c.current, got, c.want)
		}
	}
}

func TestLatestReadsTheRedirect(t *testing.T) {
	var sender, method string
	location := "https://github.com/burnersen/CryptBridge/releases/tag/v0.14.0"
	status := http.StatusFound
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		sender, method = r.Header.Get("User-Agent"), r.Method
		if r.URL.Path != "/latest" {
			t.Errorf("the redirect was followed to %s", r.URL.Path)
		}
		if len(r.URL.RawQuery) > 0 || r.Header.Get("Cookie") != "" || r.ContentLength > 0 {
			t.Errorf("the request carries more than it should: %v", r)
		}
		if location != "" {
			w.Header().Set("Location", location)
		}
		w.WriteHeader(status)
	}))
	defer server.Close()

	got, err := Latest(context.Background(), server.URL+"/latest", "0.13.2")
	if err != nil {
		t.Fatal(err)
	}
	if got.Version != "0.14.0" || got.URL != "https://github.com/burnersen/CryptBridge/releases/tag/v0.14.0" {
		t.Fatalf("got %+v", got)
	}
	if sender != "CryptBridge/0.13.2" || method != http.MethodHead {
		t.Fatalf("request sent as %q with %s", sender, method)
	}

	// Answers that name no release are errors, and the link never comes
	// from the answer: a redirect elsewhere must not become a link.
	for _, bad := range []string{
		"https://github.com/burnersen/CryptBridge/releases",
		"https://github.com/burnersen/CryptBridge/releases/tag/v0.14.0-rc1",
		"https://example.com/evil?x=/releases/tag/v9.9.9&y",
		"",
	} {
		location = bad
		if got, err := Latest(context.Background(), server.URL+"/latest", "0.13.2"); err == nil {
			t.Errorf("location %q gave %+v, want an error", bad, got)
		}
	}
	location = "https://example.com/somewhere/releases/tag/v9.9.9"
	if got, err := Latest(context.Background(), server.URL+"/latest", "0.13.2"); err != nil ||
		!strings.HasPrefix(got.URL, "https://github.com/burnersen/CryptBridge/releases/tag/v") {
		t.Errorf("a version from elsewhere must still link to the project's own page: %+v, %v", got, err)
	}

	location, status = "https://github.com/burnersen/CryptBridge/releases/tag/v0.14.0", http.StatusOK
	if _, err := Latest(context.Background(), server.URL+"/latest", "0.13.2"); err == nil {
		t.Error("an answer that is no redirect was accepted")
	}
}

// Asks GitHub for real. Run with CRYPTBRIDGE_LIVE_UPDATE=1.
func TestLatestLive(t *testing.T) {
	if os.Getenv("CRYPTBRIDGE_LIVE_UPDATE") == "" {
		t.Skip("CRYPTBRIDGE_LIVE_UPDATE not set")
	}
	got, err := Latest(context.Background(), LatestURL, "test")
	if err != nil {
		t.Fatal(err)
	}
	if !Released(got.Version) {
		t.Fatalf("got %+v", got)
	}
	t.Logf("latest release: %+v", got)
}

// CryptBridge (https://github.com/burnersen/CryptBridge)
// Copyright (C) 2026 burnersen
// SPDX-License-Identifier: GPL-3.0-only

// Package update finds out whether a newer CryptBridge has been released.
//
// It is off unless the user turned it on. One look is one request to
// GitHub for the page of the latest release; GitHub answers with the
// address of that release, which ends in its version. Nothing about the
// user, the vaults or this PC is sent beyond what every web request shows
// (the IP address) and the CryptBridge version in the request's sender
// line. Nothing is downloaded and nothing is installed: the user gets a
// note with a link to the release page.
package update

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"time"
)

// LatestURL always leads to the latest release that is no pre-release.
const LatestURL = "https://github.com/burnersen/CryptBridge/releases/latest"

// releasePage is where a release is shown, with its version filled in.
const releasePage = "https://github.com/burnersen/CryptBridge/releases/tag/v%s"

// timeout limits one look.
const timeout = 20 * time.Second

// releaseTag matches the end of the address GitHub sends for the latest
// release, e.g. ".../releases/tag/v0.14.0".
var releaseTag = regexp.MustCompile(`/releases/tag/v(\d+\.\d+\.\d+)$`)

// released matches a released CryptBridge version; builds without the
// build script are called "dev" and never look for updates.
var released = regexp.MustCompile(`^\d+\.\d+\.\d+$`)

// Release is a released version and the page that shows it.
type Release struct {
	Version string `json:"version"`
	URL     string `json:"url"`
}

// Released reports whether version is a released one, such as "0.14.0".
func Released(version string) bool {
	return released.MatchString(version)
}

// Latest asks for the latest release. url is LatestURL (tests ask a server
// of their own); current goes into the sender line of the request.
func Latest(ctx context.Context, url, current string) (Release, error) {
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	request, err := http.NewRequestWithContext(ctx, http.MethodHead, url, nil)
	if err != nil {
		return Release{}, err
	}
	request.Header.Set("User-Agent", "CryptBridge/"+current)
	client := &http.Client{
		// The answer is the redirect itself; the page behind it is not needed.
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
	response, err := client.Do(request)
	if err != nil {
		return Release{}, fmt.Errorf("ask for the latest release: %w", err)
	}
	response.Body.Close()
	if response.StatusCode < 300 || response.StatusCode > 399 {
		return Release{}, fmt.Errorf("ask for the latest release: unexpected answer %s", response.Status)
	}
	match := releaseTag.FindStringSubmatch(response.Header.Get("Location"))
	if match == nil {
		return Release{}, errors.New("ask for the latest release: the answer names no version")
	}
	// The link is made here from the version alone, never taken from the answer.
	return Release{Version: match[1], URL: fmt.Sprintf(releasePage, match[1])}, nil
}

// Newer reports whether the version latest is newer than current. Versions
// that are no released ones are never newer, and nothing is newer than them.
func Newer(latest, current string) bool {
	a, okA := parts(latest)
	b, okB := parts(current)
	if !okA || !okB {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return a[i] > b[i]
		}
	}
	return false
}

func parts(version string) ([3]int, bool) {
	var out [3]int
	if !Released(version) {
		return out, false
	}
	for i, text := range strings.Split(version, ".") {
		number, err := strconv.Atoi(text)
		if err != nil {
			return out, false
		}
		out[i] = number
	}
	return out, true
}

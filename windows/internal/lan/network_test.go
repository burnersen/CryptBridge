// CryptBridge (https://github.com/burnersen/CryptBridge)
// Copyright (C) 2026 burnersen
// SPDX-License-Identifier: GPL-3.0-only

package lan

import "testing"

func TestOnlyPublic(t *testing.T) {
	home := Network{Name: "Home", Category: CategoryPrivate}
	work := Network{Name: "corp.example", Category: CategoryDomain}
	cafe := Network{Name: "Cafe WiFi", Category: CategoryPublic}
	virtual := Network{Name: "Unidentified network", Category: CategoryPublic}

	cases := []struct {
		name     string
		networks []Network
		want     bool
	}{
		{"no network at all", nil, false},
		{"home network", []Network{home}, false},
		{"company network", []Network{work}, false},
		{"café", []Network{cafe}, true},
		{"café and a virtual adapter", []Network{cafe, virtual}, true},
		{"home and a virtual adapter", []Network{home, virtual}, false},
		{"home and café at once", []Network{home, cafe}, false},
		{"category in other case", []Network{{Name: "x", Category: "public"}}, true},
		{"unknown category counts as not public", []Network{{Name: "x", Category: "Something"}}, false},
	}
	for _, c := range cases {
		if got := OnlyPublic(c.networks); got != c.want {
			t.Errorf("%s: got %v, want %v", c.name, got, c.want)
		}
	}
	if got := PublicNames([]Network{home, cafe, virtual}); got != "Cafe WiFi, Unidentified network" {
		t.Errorf("PublicNames: %q", got)
	}
}

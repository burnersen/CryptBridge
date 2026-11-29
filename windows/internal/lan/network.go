// CryptBridge (https://github.com/burnersen/CryptBridge)
// Copyright (C) 2026 burnersen
// SPDX-License-Identifier: GPL-3.0-only

package lan

import "strings"

// Windows' classes of a network.
const (
	CategoryPublic  = "Public"
	CategoryPrivate = "Private"
	CategoryDomain  = "DomainAuthenticated"
)

// Network is a network connection as Windows classifies it.
type Network struct {
	Name     string `json:"name"`
	Adapter  string `json:"adapter"`
	Category string `json:"category"` // "Private", "Public" or "DomainAuthenticated"
}

// OnlyPublic reports whether this PC is connected to public networks only:
// a hotel, a café, a train. The LAN access pauses there. The server listens
// on every connection of the PC, and CryptBridge's firewall rule keeps
// public networks out, but only the Windows firewall enforces that rule: if
// it is off, replaced by another firewall, or another rule lets rclone in
// everywhere, the drives would be offered to strangers.
//
// With a home network among the connections the access runs, as the devices
// at home need it; the firewall rule keeps the public ones out. No network
// at all is not public either: there is nobody to offer anything to.
func OnlyPublic(networks []Network) bool {
	if len(networks) == 0 {
		return false
	}
	for _, network := range networks {
		if !strings.EqualFold(network.Category, CategoryPublic) {
			return false
		}
	}
	return true
}

// PublicNames lists the names of the public networks, for a message.
func PublicNames(networks []Network) string {
	var names []string
	for _, network := range networks {
		if strings.EqualFold(network.Category, CategoryPublic) && network.Name != "" {
			names = append(names, network.Name)
		}
	}
	return strings.Join(names, ", ")
}

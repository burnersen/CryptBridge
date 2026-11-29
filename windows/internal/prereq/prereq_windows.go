// CryptBridge (https://github.com/burnersen/CryptBridge)
// Copyright (C) 2026 burnersen
// SPDX-License-Identifier: GPL-3.0-only

//go:build windows

package prereq

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"syscall"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"
)

// winFspKeys are where the WinFsp installer records its folder. The 32-bit
// view is the usual one (measured: HKLM\SOFTWARE\WOW6432Node\WinFsp).
var winFspKeys = []string{`SOFTWARE\WOW6432Node\WinFsp`, `SOFTWARE\WinFsp`}

// WinFspInstalled reports whether WinFsp is installed and returns its
// folder. The registry entry alone is not trusted: the driver DLL must exist.
func WinFspInstalled() (string, bool) {
	for _, keyPath := range winFspKeys {
		key, err := registry.OpenKey(registry.LOCAL_MACHINE, keyPath, registry.QUERY_VALUE)
		if err != nil {
			continue
		}
		dir, _, err := key.GetStringValue("InstallDir")
		key.Close()
		if err != nil || dir == "" {
			continue
		}
		if _, err := os.Stat(filepath.Join(dir, "bin", "winfsp-x64.dll")); err == nil {
			return dir, true
		}
	}
	return "", false
}

// hiddenWindow keeps short-lived helper processes from opening a console.
func hiddenWindow() *syscall.SysProcAttr {
	return &syscall.SysProcAttr{HideWindow: true, CreationFlags: windows.CREATE_NO_WINDOW}
}

// Results of Windows' installer (msiexec) that are no failure of ours.
const (
	msiUserCancelled  = 1602 // the user closed the installer or said no to Windows' question
	msiRebootRequired = 3010 // installed; Windows wants a restart
)

// ErrWinFspCancelled: the user closed the WinFsp installer before it was done.
var ErrWinFspCancelled = errors.New("the WinFsp installation was cancelled")

// RunWinFspInstaller starts Windows' installer with the downloaded WinFsp
// package and waits until the user is through with it. The installer shows
// its own window and Windows asks for permission, exactly as when the file
// is opened by hand. The file is checked once more right before it starts.
// It reports whether Windows asks for a restart.
func RunWinFspInstaller(path string) (restart bool, err error) {
	if err := VerifyWinFspInstaller(path); err != nil {
		return false, err
	}
	// From the system folder rather than the PATH, which other programs can change.
	system, err := windows.GetSystemDirectory()
	if err != nil {
		return false, fmt.Errorf("find the Windows system folder: %w", err)
	}
	cmd := exec.Command(filepath.Join(system, "msiexec.exe"), "/i", path)
	err = cmd.Run()
	var exit *exec.ExitError
	switch {
	case err == nil:
		return false, nil
	case errors.As(err, &exit) && exit.ExitCode() == msiRebootRequired:
		return true, nil
	case errors.As(err, &exit) && exit.ExitCode() == msiUserCancelled:
		return false, ErrWinFspCancelled
	case errors.As(err, &exit):
		return false, fmt.Errorf("the WinFsp installer ended with code %d", exit.ExitCode())
	}
	return false, fmt.Errorf("start the WinFsp installer: %w", err)
}

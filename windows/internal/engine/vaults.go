// CryptBridge (https://github.com/burnersen/CryptBridge)
// Copyright (C) 2026 burnersen
// SPDX-License-Identifier: GPL-3.0-only

package engine

import (
	"context"
	"errors"
	"fmt"
	"io/fs"
	"slices"
	"strings"
	"time"

	"github.com/burnersen/CryptBridge/windows/internal/cloud"
	"github.com/burnersen/CryptBridge/windows/internal/drive"
	"github.com/burnersen/CryptBridge/windows/internal/prereq"
	"github.com/burnersen/CryptBridge/windows/internal/rcd"
	"github.com/burnersen/CryptBridge/windows/internal/settings"
	"github.com/burnersen/CryptBridge/windows/internal/tuning"
	"github.com/burnersen/CryptBridge/windows/internal/vault"
)

// VaultState is what the drive of one vault is doing, in one word.
type VaultState string

const (
	StateDisconnected VaultState = "disconnected"
	StateConnecting   VaultState = "connecting"
	StateConnected    VaultState = "connected"
	StateReconnecting VaultState = "reconnecting"
	StateWaiting      VaultState = "waiting" // a local vault waits for its folder (drive not plugged in)
	StateError        VaultState = "error"
)

const (
	// spaceEvery is how often the free space of a local vault's disk is read.
	spaceEvery = 30 * time.Second

	// volumePrefix: Explorer shows a drive as "<name> (\\CryptBridge)".
	volumePrefix = `\\CryptBridge\`
)

// vaultRuntime is what the engine knows about a vault beyond its settings.
// It is guarded by Engine.mu.
type vaultRuntime struct {
	want          bool // the user wants the drive connected
	state         VaultState
	message       string
	status        drive.Status
	fingerprint   string
	folder        drive.FolderID // local: the folder the drive was connected to
	space         *drive.Space   // local: the disk of the folder
	spaceAt       time.Time
	counting      *SizeProgress // a size count is running
	sizeError     string
	nextCount     time.Time // local: next automatic size count
	otherFolder   bool      // local: the keys fit, but it is not the folder the vault was last connected to
	reconnectTry  int
	nextReconnect time.Time
}

// VaultSnapshot is what the window and the tray show about one vault.
type VaultSnapshot struct {
	ID          string               `json:"id"`
	Name        string               `json:"name"`
	Kind        string               `json:"kind"`
	Account     string               `json:"account"`     // kind cloud: ID of the account
	AccountName string               `json:"accountName"` // kind cloud: name of the account
	Letter      string               `json:"letter"`
	AutoConnect bool                 `json:"autoConnect"`
	Location    string               `json:"location"` // folder in the cloud or on this PC; "" while locked
	HasKeys     bool                 `json:"hasKeys"`
	State       VaultState           `json:"state"`
	Message     string               `json:"message"`
	Fingerprint string               `json:"fingerprint"`
	Drive       drive.Status         `json:"drive"`
	Space       *drive.Space         `json:"space"` // local vaults: the disk; cloud: see AccountSnapshot.Usage
	Size        *settings.SizeRecord `json:"size"`
	Counting    *SizeProgress        `json:"counting"`
	SizeError   string               `json:"sizeError"`
	OtherFolder bool                 `json:"otherFolder"` // see Engine.UseFolder
	Profile     string               `json:"profile"`     // cloud vaults: what the vault is used for, see package tuning
	Tuning      tuning.Values        `json:"tuning"`      // cloud vaults: the values of the profile
	// SheetConfirmed: the emergency sheet is printed or written down (see
	// Engine.ConfirmSheet). The window reminds until then.
	SheetConfirmed bool `json:"sheetConfirmed"`
}

// runtimeLocked returns the runtime state of a vault; the caller holds mu.
func (e *Engine) runtimeLocked(id string) *vaultRuntime {
	rt, ok := e.vaults[id]
	if !ok {
		rt = &vaultRuntime{state: StateDisconnected}
		e.vaults[id] = rt
	}
	return rt
}

// update changes the runtime state of a vault under mu.
func (e *Engine) update(id string, change func(rt *vaultRuntime)) {
	e.mu.Lock()
	change(e.runtimeLocked(id))
	e.mu.Unlock()
}

// wants reports whether the user wants the drive of a vault connected.
func (e *Engine) wants(id string) bool {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.runtimeLocked(id).want
}

func (e *Engine) vaultSnapshotLocked(v settings.Vault) VaultSnapshot {
	rt := e.runtimeLocked(v.ID)
	snap := VaultSnapshot{
		ID:          v.ID,
		Name:        v.Name,
		Kind:        v.Kind,
		Account:     v.Account,
		Letter:      v.Letter,
		AutoConnect: v.AutoConnect,
		Location:    location(v),
		HasKeys:     v.HasKeys(),
		State:       rt.state,
		Message:     rt.message,
		Fingerprint: rt.fingerprint,
		Drive:       rt.status,
		Space:       rt.space,
		Size:        v.LastSize,
		Counting:    rt.counting,
		SizeError:   rt.sizeError,
		OtherFolder: rt.otherFolder,
		Profile:     profileOf(v),
		Tuning:      v.Tuning(),

		SheetConfirmed: v.SheetConfirmed,
	}
	if snap.Drive.Transfers == nil {
		snap.Drive.Transfers = []drive.Transfer{}
	}
	if v.Kind == settings.KindCloud {
		a, _ := e.settings.Account(v.Account)
		snap.AccountName = a.Name
		if !a.SignedIn() && rt.state == StateDisconnected {
			snap.Message = fmt.Sprintf("Sign in to %s to connect this drive.", a.Name)
		}
	}
	return snap
}

// profileOf names the profile a vault uses: Films unless another one the
// program knows is stored.
func profileOf(v settings.Vault) string {
	if tuning.Known(v.Profile) {
		return v.Profile
	}
	return tuning.Films
}

// errFolderMissing: the folder of a local vault is not there, usually
// because its USB drive is not plugged in.
type errFolderMissing struct {
	path string
}

func (e *errFolderMissing) Error() string {
	return fmt.Sprintf("the folder %s is not there — is its drive plugged in?", e.path)
}

// errWrongFolder: the folder of a vault does not hold the vault — the keys
// do not open it (for example because another USB drive got the drive
// letter, or another cloud folder took its place), or it is empty although
// a vault always holds at least its check file (the vault folder was moved
// or renamed).
type errWrongFolder struct {
	name, path string
	empty      bool
	account    string // the name of the cloud account holding the folder; "" for a folder of this PC
}

func (e *errWrongFolder) Error() string {
	const nothingDone = "Nothing was connected and nothing was written"
	switch {
	case e.account != "" && e.empty:
		return fmt.Sprintf("the folder %s in %s is empty or gone, but the vault %q is not — was it renamed or moved? %s",
			e.path, e.account, e.name, nothingDone)
	case e.account != "":
		return fmt.Sprintf("the keys of %q do not open the folder %s in %s — was another folder put in its place? %s",
			e.name, e.path, e.account, nothingDone)
	case e.empty:
		return fmt.Sprintf("the folder %s is empty, but the vault %q is not — was the vault folder moved? %s",
			e.path, e.name, nothingDone)
	}
	return fmt.Sprintf("the keys of %q do not open the folder %s — maybe another drive got this drive letter. %s",
		e.name, e.path, nothingDone)
}

// errNotChecked: the cloud service could not be asked whether the vault's
// folder still holds the vault, for example while this PC is offline.
// Nothing is connected unchecked; the drive keeps trying as after a refused
// sign-in.
type errNotChecked struct {
	account string // the name of the cloud account
	err     error
}

func (e *errNotChecked) Error() string {
	return fmt.Sprintf("the vault could not be checked in %s, so its drive was not connected: %v", e.account, e.err)
}

func (e *errNotChecked) Unwrap() error { return e.err }

// errOtherFolder: the keys open the folder, but it is not the folder the
// vault was last connected to — a copy of the vault on another USB drive, or
// the vault moved to a new disk. Working on a copy without noticing would
// let the copies drift apart, so the user decides (Engine.UseFolder).
type errOtherFolder struct {
	name, path string
}

func (e *errOtherFolder) Error() string {
	return fmt.Sprintf("%s holds the vault %q, but it is not the folder the drive was last connected to — "+
		"another drive with a copy, or the vault moved? Nothing was connected. If this is the vault you want to "+
		"work with from now on, use this folder", e.path, e.name)
}

// Connect connects the drive of a vault. A local vault whose folder is
// missing waits for it and connects as soon as it appears.
func (e *Engine) Connect(ctx context.Context, id string) error {
	e.actionMu.Lock()
	defer e.actionMu.Unlock()
	err := e.connectVaultLocked(ctx, id)
	e.syncLANLocked(ctx, "")
	return err
}

// UseFolder connects a local vault to the folder now at its place although
// it is not the folder it was last connected to (see errOtherFolder). The
// keys are checked as always.
func (e *Engine) UseFolder(ctx context.Context, id string) error {
	e.actionMu.Lock()
	defer e.actionMu.Unlock()
	err := e.connectWithLocked(ctx, id, true)
	e.syncLANLocked(ctx, "")
	return err
}

// ConnectAll connects every drive. It returns the first problem; every
// drive shows its own.
func (e *Engine) ConnectAll(ctx context.Context) error {
	e.actionMu.Lock()
	defer e.actionMu.Unlock()
	var first error
	for _, v := range e.currentSettings().Vaults {
		if err := e.connectVaultLocked(ctx, v.ID); err != nil && first == nil {
			first = fmt.Errorf("%s (%s:): %w", v.Name, v.Letter, err)
		}
	}
	e.syncLANLocked(ctx, "")
	return first
}

func (e *Engine) connectVaultLocked(ctx context.Context, id string) error {
	return e.connectWithLocked(ctx, id, false)
}

// connectWithLocked connects a drive; with otherFolder, a local vault may
// use a folder other than the one it was last connected to.
func (e *Engine) connectWithLocked(ctx context.Context, id string, otherFolder bool) error {
	if e.isLocked() {
		return errLocked
	}
	v, ok := e.currentSettings().Vault(id)
	if !ok {
		return errUnknownVault
	}
	if !v.HasKeys() {
		return errors.New("the keys of this vault are missing")
	}
	e.update(id, func(rt *vaultRuntime) {
		rt.want = true
		rt.state = StateConnecting
		rt.message = ""
		rt.otherFolder = false
	})
	e.publish()

	folder, err := e.mountLocked(ctx, v, otherFolder)
	if err != nil {
		e.connectFailed(v, err)
		var missing *errFolderMissing
		if errors.As(err, &missing) {
			return nil // the drive waits for its folder; its state says so
		}
		return err
	}
	e.markConnected(v, e.readStatus(ctx, v), folder)
	return e.rememberFolderLocked(v, folder)
}

// rememberFolderLocked keeps the mark of the folder a local vault is
// connected to, so that a copy elsewhere is recognised later.
func (e *Engine) rememberFolderLocked(v settings.Vault, folder drive.FolderID) error {
	mark := settings.FolderMark{Volume: folder.Volume, Index: folder.Index}
	if v.Kind != settings.KindLocal || folder == (drive.FolderID{}) || (v.Folder != nil && *v.Folder == mark) {
		return nil
	}
	s := e.currentSettings()
	index := slices.IndexFunc(s.Vaults, func(other settings.Vault) bool { return other.ID == v.ID })
	if index < 0 {
		return nil
	}
	s.Vaults[index].Folder = &mark
	if err := e.saveSettings(s); err != nil {
		return fmt.Errorf("the drive is connected, but CryptBridge could not remember its folder: %w", err)
	}
	e.mu.Lock()
	e.settings = s
	e.mu.Unlock()
	return nil
}

// connectFailed shows why a drive did not connect and decides whether it
// keeps trying in the background.
func (e *Engine) connectFailed(v settings.Vault, err error) {
	autoReconnect := e.currentSettings().AutoReconnect
	var missing *errFolderMissing
	var other *errOtherFolder
	var unchecked *errNotChecked
	e.update(v.ID, func(rt *vaultRuntime) {
		switch {
		case errors.As(err, &missing):
			rt.state = StateWaiting
			rt.message = "Waiting for " + missing.path + " — plug in its drive and the vault connects by itself."
		case errors.As(err, &other):
			rt.want = false
			rt.state = StateError
			rt.message = err.Error()
			rt.otherFolder = true
		case (cloud.IsSignInProblem(err) || errors.As(err, &unchecked)) && autoReconnect:
			// Keep trying: the drive comes by itself once the service
			// accepts the sign-in again and answers the check of the vault.
			rt.state = StateError
			rt.message = err.Error()
		default:
			rt.want = false
			rt.state = StateError
			rt.message = err.Error()
		}
	})
	e.publish()
}

// mountLocked connects the drive of a vault after the checks that keep a
// vault safe. It returns the ID of a local vault's folder. With otherFolder,
// a local vault may use a folder other than the one it was last connected to.
func (e *Engine) mountLocked(ctx context.Context, v settings.Vault, otherFolder bool) (drive.FolderID, error) {
	if err := e.ensureWinFsp(); err != nil {
		return drive.FolderID{}, err
	}
	local := v.Kind == settings.KindLocal
	account, _ := e.currentSettings().Account(v.Account)
	if !local && !account.SignedIn() {
		return drive.FolderID{}, fmt.Errorf("sign in to %s first", account.Name)
	}
	if err := e.prepareLocked(ctx); err != nil {
		return drive.FolderID{}, err
	}
	e.mu.Lock()
	client := e.client
	cache := e.settings.Cache
	e.mu.Unlock()

	if status, err := drive.ReadStatus(ctx, client, remoteOf(v), v.Letter); err == nil && status.Mounted {
		return currentFolderID(v), nil
	}
	var folder drive.FolderID
	if local {
		var err error
		if folder, err = checkLocalFolder(ctx, client, v, otherFolder); err != nil {
			return drive.FolderID{}, err
		}
	} else if err := e.checkCloudFolderLocked(ctx, client, account, v); err != nil {
		return drive.FolderID{}, err
	}
	err := drive.Mount(ctx, client, drive.Settings{
		Remote:            remoteOf(v),
		Letter:            v.Letter,
		VolumeName:        volumePrefix + v.Name,
		CacheMaxSize:      cache.MaxSize,
		CacheMinFreeSpace: cache.MinFreeSpace,
		Tuning:            v.Tuning(),
		Local:             local,
		NoChangeReports:   serviceOf(account).NoChangeReports,
		Hide:              []string{vault.CheckFileName}, // it stays in the vault, but people took it for clutter
	})
	return folder, err
}

// ensureWinFsp checks once that WinFsp is installed.
func (e *Engine) ensureWinFsp() error {
	e.mu.Lock()
	installed := e.winFsp
	e.mu.Unlock()
	if installed {
		return nil
	}
	if _, ok := prereq.WinFspInstalled(); !ok {
		return fmt.Errorf("WinFsp is not installed. It lets Windows show a vault as a drive; download it from %s", prereq.WinFspDownloadURL)
	}
	e.mu.Lock()
	e.winFsp = true
	e.mu.Unlock()
	return nil
}

// checkLocalFolder makes sure the folder of a local vault is there and is
// really this vault before its drive is connected. Without the check, rclone
// would create a missing folder anew with the first file written — on
// whatever disk has the drive letter now (measured with rclone 1.75.1).
// Without otherFolder, it must also be the very folder the vault was last
// connected to, not a copy.
func checkLocalFolder(ctx context.Context, client *rcd.Client, v settings.Vault, otherFolder bool) (drive.FolderID, error) {
	path := localPath(v)
	folder, err := drive.IdentifyFolder(path)
	if errors.Is(err, fs.ErrNotExist) {
		return drive.FolderID{}, &errFolderMissing{path: path}
	}
	if err != nil {
		return drive.FolderID{}, err
	}
	check, err := verifyFolder(ctx, client, v, "")
	if err != nil {
		return drive.FolderID{}, err
	}
	if !otherFolder && v.Folder != nil && (drive.FolderID{Volume: v.Folder.Volume, Index: v.Folder.Index}) != folder {
		return drive.FolderID{}, &errOtherFolder{name: v.Name, path: path}
	}
	if err := restoreCheckFile(ctx, client, v, check); err != nil {
		return drive.FolderID{}, err
	}
	return folder, nil
}

// checkCloudFolderLocked makes sure, before a cloud drive is connected, that
// the service accepts the sign-in of its account and that the vault's
// folder still holds this vault. A renamed or replaced folder would
// otherwise appear as an empty drive, and files copied to it would land
// beside the vault. Without an answer from the service nothing is connected
// (errNotChecked).
func (e *Engine) checkCloudFolderLocked(ctx context.Context, client *rcd.Client, account settings.Account, v settings.Vault) error {
	if err := e.checkSignInLocked(ctx, client, account); err != nil {
		return err
	}
	checkCtx, cancel := context.WithTimeout(ctx, keyCheckTimeout)
	defer cancel()
	check, err := verifyFolder(checkCtx, client, v, account.Name)
	var wrong *errWrongFolder
	if errors.As(err, &wrong) {
		return err
	}
	if err != nil {
		return &errNotChecked{account: account.Name, err: err}
	}
	if err := restoreCheckFile(checkCtx, client, v, check); err != nil {
		return &errNotChecked{account: account.Name, err: err}
	}
	return nil
}

// verifyFolder makes sure the keys of v open the vault in its folder: wrong
// keys would write files that the right keys cannot read, and an empty
// folder means the vault is no longer where it was. account is the name of
// the cloud account holding the folder, "" for a folder of this PC.
func verifyFolder(ctx context.Context, client *rcd.Client, v settings.Vault, account string) (vault.Verification, error) {
	base, cfg := placeOf(v)
	check, err := vault.Verify(ctx, client, base, cfg)
	if err != nil {
		return check, err
	}
	wrong := &errWrongFolder{name: v.Name, path: location(v), account: account}
	switch check.Verdict {
	case vault.VerdictMismatch:
		return check, wrong
	case vault.VerdictEmpty:
		wrong.empty = true
		return check, wrong
	}
	return check, nil
}

// restoreCheckFile puts the check file back into a vault whose keys were
// just proven but which lost it, so that later checks are quick and certain.
func restoreCheckFile(ctx context.Context, client *rcd.Client, v settings.Vault, check vault.Verification) error {
	if check.Verdict == vault.VerdictUnverifiable || check.HasCheckFile {
		return nil
	}
	return vault.WriteCheckFile(ctx, client, remoteOf(v))
}

// currentFolderID returns the ID of a local vault's folder now, or the zero
// ID if it cannot be read; the zero ID is filled in by the next look.
func currentFolderID(v settings.Vault) drive.FolderID {
	if v.Kind != settings.KindLocal {
		return drive.FolderID{}
	}
	folder, _ := drive.IdentifyFolder(localPath(v))
	return folder
}

// readStatus reads the status of a vault's drive; a failure gives an empty
// status, which the next look of the monitor replaces.
func (e *Engine) readStatus(ctx context.Context, v settings.Vault) drive.Status {
	e.mu.Lock()
	client := e.client
	e.mu.Unlock()
	if client == nil {
		return drive.Status{}
	}
	status, _ := drive.ReadStatus(ctx, client, remoteOf(v), v.Letter)
	return status
}

func (e *Engine) markConnected(v settings.Vault, status drive.Status, folder drive.FolderID) {
	e.update(v.ID, func(rt *vaultRuntime) {
		rt.want = true
		rt.state = StateConnected
		rt.message = ""
		rt.status = status
		rt.folder = folder
		rt.otherFolder = false
		rt.reconnectTry = 0
		rt.nextReconnect = time.Time{}
	})
	e.publish()
}

// Disconnect removes the drive of a vault. Without force it refuses while
// uploads are still running and returns an *UploadsPendingError.
func (e *Engine) Disconnect(ctx context.Context, id string, force bool) error {
	e.actionMu.Lock()
	defer e.actionMu.Unlock()
	if e.isLocked() {
		return nil // the lock closes the drives by itself
	}
	v, ok := e.currentSettings().Vault(id)
	if !ok {
		return errUnknownVault
	}
	return e.disconnectVaultLocked(ctx, v, force)
}

// DisconnectAll removes every drive. Without force it refuses while any
// drive is still uploading, and nothing is disconnected then.
func (e *Engine) DisconnectAll(ctx context.Context, force bool) error {
	e.actionMu.Lock()
	defer e.actionMu.Unlock()
	if e.isLocked() {
		return nil
	}
	return e.disconnectAllLocked(ctx, force)
}

func (e *Engine) disconnectAllLocked(ctx context.Context, force bool) error {
	s := e.currentSettings()
	if !force {
		if err := e.ensureNoUploadsAnywhere(ctx, s.Vaults); err != nil {
			return err
		}
	}
	e.stopLANLocked(ctx) // once, instead of changing it for every drive
	var first error
	for _, v := range s.Vaults {
		if err := e.disconnectVaultLocked(ctx, v, true); err != nil && first == nil {
			first = fmt.Errorf("%s (%s:): %w", v.Name, v.Letter, err)
		}
	}
	return first
}

func (e *Engine) disconnectVaultLocked(ctx context.Context, v settings.Vault, force bool) error {
	e.mu.Lock()
	client := e.client
	e.mu.Unlock()
	if client == nil {
		e.setDisconnected(v.ID)
		return nil
	}
	status, err := drive.ReadStatus(ctx, client, remoteOf(v), v.Letter)
	if err != nil {
		return err
	}
	if !status.Mounted {
		e.setDisconnected(v.ID)
		return nil
	}
	if !force {
		if err := e.ensureNoUploads(ctx, client, v, status); err != nil {
			return err
		}
	}
	e.withdrawFromLANLocked(ctx, v)
	if err := drive.Unmount(ctx, client, v.Letter); err != nil {
		e.syncLANLocked(ctx, "") // the drive stays: share it again
		return err
	}
	e.setDisconnected(v.ID)
	return nil
}

// ensureNoUploads returns an *UploadsPendingError if a drive is uploading,
// looking twice so that a file written a moment ago is not missed.
func (e *Engine) ensureNoUploads(ctx context.Context, client *rcd.Client, v settings.Vault, first drive.Status) error {
	if pending := e.pendingOf(v, first); pending > 0 {
		return &UploadsPendingError{Count: pending}
	}
	select {
	case <-ctx.Done():
		return ctx.Err()
	case <-time.After(settleTime):
	}
	second, err := drive.ReadStatus(ctx, client, remoteOf(v), v.Letter)
	if err != nil {
		return err
	}
	if pending := e.pendingOf(v, second); pending > 0 {
		return &UploadsPendingError{Count: pending}
	}
	return nil
}

// pendingOf counts the files of a drive that are not safely in the vault
// yet. rclone's upload queue knows a file only once it is closed; a file
// that is still being copied onto the drive is only marked "Dirty" in the
// cache. Disconnecting then would cut it off, and rclone would upload the
// cut-off file later as if it were complete. So the larger count wins.
func (e *Engine) pendingOf(v settings.Vault, status drive.Status) int {
	pending := status.PendingUploads()
	if !status.Mounted {
		return pending
	}
	e.mu.Lock()
	cacheDir := e.settings.Cache.Dir
	e.mu.Unlock()
	if dirty, err := drive.WaitingUploads(cacheDir, remoteName(v.ID)); err == nil && dirty > pending {
		return dirty
	}
	return pending
}

// ensureNoUploadsAnywhere is ensureNoUploads for all connected drives,
// counting the pending files of all of them.
func (e *Engine) ensureNoUploadsAnywhere(ctx context.Context, vaults []settings.Vault) error {
	e.mu.Lock()
	client := e.client
	e.mu.Unlock()
	if client == nil {
		return nil
	}
	count := func() (int, bool, error) {
		total, mounted := 0, false
		for _, v := range vaults {
			status, err := drive.ReadStatus(ctx, client, remoteOf(v), v.Letter)
			if err != nil {
				return 0, false, err
			}
			total += e.pendingOf(v, status)
			mounted = mounted || status.Mounted
		}
		return total, mounted, nil
	}
	pending, mounted, err := count()
	if err != nil || pending > 0 || !mounted {
		if pending > 0 {
			return &UploadsPendingError{Count: pending}
		}
		return err
	}
	select {
	case <-ctx.Done():
		return ctx.Err()
	case <-time.After(settleTime):
	}
	if pending, _, err = count(); err != nil {
		return err
	}
	if pending > 0 {
		return &UploadsPendingError{Count: pending}
	}
	return nil
}

func (e *Engine) setDisconnected(id string) {
	e.update(id, func(rt *vaultRuntime) {
		rt.want = false
		rt.state = StateDisconnected
		rt.message = ""
		rt.status = drive.Status{}
		rt.folder = drive.FolderID{}
	})
	e.publish()
}

// watchVaultLocked is the monitor's look at one vault: its drive status,
// the folder of a connected local vault, and reconnecting a drive that was
// lost or whose folder came back.
func (e *Engine) watchVaultLocked(ctx context.Context, client *rcd.Client, s settings.Settings, v settings.Vault) {
	status, err := drive.ReadStatus(ctx, client, remoteOf(v), v.Letter)
	if err != nil {
		return
	}
	e.mu.Lock()
	rt := e.runtimeLocked(v.ID)
	rt.status = status
	want, state, folder := rt.want, rt.state, rt.folder
	e.mu.Unlock()

	local := v.Kind == settings.KindLocal
	if local && status.Mounted {
		if why, replaced := folderGone(v, folder); why != "" {
			e.closeLostFolderLocked(ctx, client, v, status, why, replaced)
			return
		}
		if folder == (drive.FolderID{}) {
			e.update(v.ID, func(rt *vaultRuntime) { rt.folder = currentFolderID(v) })
		}
		e.refreshSpace(v)
		e.countAutomaticallyLocked(ctx, client, v)
	}

	switch {
	case want && !status.Mounted && local:
		if _, err := drive.IdentifyFolder(localPath(v)); errors.Is(err, fs.ErrNotExist) {
			if state != StateWaiting {
				e.connectFailed(v, &errFolderMissing{path: localPath(v)})
			}
			return
		}
		// The folder is there (again): connect, after checking the keys.
		e.reconnectLocked(ctx, v, "the folder is there again", true)
	case want && !status.Mounted:
		e.reconnectLocked(ctx, v, "the drive disappeared", false)
	case want && status.Mounted && state != StateConnected:
		e.markConnected(v, status, currentFolderID(v))
	}
}

// folderGone tells why the folder of a connected local vault cannot be used
// any more, or returns "" while it is fine. The folder is the one the drive
// was connected to: a new folder of the same name — which rclone itself
// creates when it writes after the folder was moved away — is reported as
// replaced.
func folderGone(v settings.Vault, connected drive.FolderID) (why string, replaced bool) {
	path := localPath(v)
	now, err := drive.IdentifyFolder(path)
	switch {
	case errors.Is(err, fs.ErrNotExist):
		return "The folder " + path + " disappeared while the drive was connected — was its drive unplugged without disconnecting first?", false
	case err != nil:
		return "", false // cannot tell; keep the drive
	case connected != (drive.FolderID{}) && now != connected:
		return "The folder " + path + " was moved or replaced while the drive was connected.", true
	}
	return "", false
}

// closeLostFolderLocked closes the drive of a local vault whose folder is
// gone, at once: every further write would make rclone create the folder
// anew. Files still waiting stay in the cache and are written when the
// vault connects again. A folder that is merely missing (drive unplugged)
// is waited for; a replaced folder is not connected again by itself — the
// user has to look at what happened first.
func (e *Engine) closeLostFolderLocked(ctx context.Context, client *rcd.Client, v settings.Vault, status drive.Status, why string, replaced bool) {
	e.withdrawFromLANLocked(ctx, v)
	_ = drive.Unmount(ctx, client, v.Letter)
	message := why + " The drive was closed to protect the vault."
	if pending := status.PendingUploads(); pending > 0 {
		message += fmt.Sprintf(" %d file(s) still wait on this PC and are written into the vault when it connects again.", pending)
	}
	if replaced {
		message += " Put the vault folder back in its place, then click Connect."
	}
	e.update(v.ID, func(rt *vaultRuntime) {
		rt.state = StateWaiting
		if replaced {
			rt.want = false
			rt.state = StateError
		}
		rt.message = message
		rt.status = drive.Status{}
		rt.folder = drive.FolderID{}
	})
	e.publish()
}

// refreshSpace reads the free space of a local vault's disk now and then.
func (e *Engine) refreshSpace(v settings.Vault) {
	e.mu.Lock()
	due := time.Since(e.runtimeLocked(v.ID).spaceAt) >= spaceEvery
	e.mu.Unlock()
	if !due {
		return
	}
	space, err := drive.DiskSpace(localPath(v))
	e.update(v.ID, func(rt *vaultRuntime) {
		rt.spaceAt = time.Now()
		if err == nil {
			rt.space = &space
		}
	})
}

// reconnectLocked brings a drive back after rclone or the mount got lost,
// with growing pauses between attempts. With always, it tries even when
// automatic reconnects are off: the user asked for the drive by connecting
// a vault that waits for its folder.
func (e *Engine) reconnectLocked(ctx context.Context, v settings.Vault, reason string, always bool) {
	if !always && !e.currentSettings().AutoReconnect {
		e.update(v.ID, func(rt *vaultRuntime) {
			rt.want = false
			rt.state = StateError
			rt.message = "The drive was lost: " + reason + ". Click Connect to try again."
		})
		e.publish()
		return
	}
	e.mu.Lock()
	rt := e.runtimeLocked(v.ID)
	if time.Now().Before(rt.nextReconnect) {
		e.mu.Unlock()
		return
	}
	delay := reconnectDelays[min(rt.reconnectTry, len(reconnectDelays)-1)]
	rt.reconnectTry++
	rt.nextReconnect = time.Now().Add(delay)
	attempt := rt.reconnectTry
	rt.state = StateReconnecting
	rt.message = fmt.Sprintf("Reconnecting (attempt %d): %s.", attempt, reason)
	e.mu.Unlock()
	e.publish()

	folder, err := e.mountLocked(ctx, v, false)
	var missing *errFolderMissing
	var wrong *errWrongFolder
	var other *errOtherFolder
	switch {
	case err == nil:
		e.markConnected(v, e.readStatus(ctx, v), folder)
		if err := e.rememberFolderLocked(v, folder); err != nil {
			e.update(v.ID, func(rt *vaultRuntime) { rt.message = err.Error() })
			e.publish()
		}
	case errors.As(err, &missing), errors.As(err, &wrong), errors.As(err, &other):
		e.connectFailed(v, err)
	default:
		e.update(v.ID, func(rt *vaultRuntime) {
			rt.want = true // keep trying
			rt.state = StateReconnecting
			rt.message = fmt.Sprintf("Reconnect attempt %d failed: %v. Next try in %s.", attempt, err, delay)
		})
		e.publish()
	}
}

// OpenDriveLetter returns the letter of a connected drive, for opening it
// in Explorer.
func (e *Engine) OpenDriveLetter(id string) (string, error) {
	e.mu.Lock()
	defer e.mu.Unlock()
	v, ok := e.settings.Vault(id)
	if !ok {
		return "", errUnknownVault
	}
	if !e.runtimeLocked(id).status.Mounted {
		return "", fmt.Errorf("drive %s: is not connected", v.Letter)
	}
	return v.Letter, nil
}

// describe returns "name (X:)" for messages.
func describe(v settings.Vault) string {
	return strings.TrimSpace(v.Name) + " (" + v.Letter + ":)"
}

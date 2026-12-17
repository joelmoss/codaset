package api

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// A stdio server lives for one caller. CLI callers span processes and must explicitly identify
// their session: even siblings can be independent agents.
var stdioSession = rand.Text()

func (c *Client) observationPath() (string, error) {
	path, legacy, err := c.observationKeys()
	if err != nil {
		return "", err
	}
	if legacy != "" {
		adopt(legacy, path)
	}
	return path, nil
}

// observationKeys returns the observation path and, once /context sends the email, the path
// keyed on the account ID that it replaces.
func (c *Client) observationKeys() (path, legacy string, err error) {
	root, err := os.UserCacheDir()
	if err != nil {
		return "", "", err
	}
	session := os.Getenv("CODASET_SESSION")
	if c.label == "mcp" {
		session = stdioSession
	}
	// A reset recreates the account with a new ID but the same email. Keying on the email keeps
	// the old observation, so the next read reports the change and writes stay refused until then.
	dir := filepath.Join(root, "codaset")
	path = filepath.Join(dir, digest([]string{c.Context.Host, c.Context.User.ID, c.label, session})+".dataset")
	if email := strings.ToLower(strings.TrimSpace(c.Context.User.Email)); email != "" {
		legacy = path
		path = filepath.Join(dir, digest([]string{c.Context.Host, "email:" + email, c.label, session})+".dataset")
	}
	return path, legacy, nil
}

// lockLegacyEntry takes the lock of the same pending entry under the ID key, so an identical
// write in flight there refuses this one, and adopts a journal it left. Its writer holds that
// lock until it retires the journal, and adopt skips a locked entry, so without this an
// identical write under the email key would find no journal and send a second request. Only a
// process that wrote before the email arrived leaves an ID-keyed cache, so skip when none exists.
func (c *Client) lockLegacyEntry(path string) (func(), error) {
	_, legacy, err := c.observationKeys()
	if err != nil || legacy == "" {
		return func() {}, nil
	}
	root, err := c.datasetDir(c.Context.DatasetID)
	if err != nil {
		return nil, err
	}
	rel, err := filepath.Rel(root, path)
	if err != nil {
		return nil, observationError()
	}
	legacyRoot := filepath.Join(legacy+".cache", filepath.Base(root))
	if _, err := os.Stat(legacyRoot); errors.Is(err, os.ErrNotExist) {
		return func() {}, nil
	}
	old := filepath.Join(legacyRoot, rel)
	if os.MkdirAll(filepath.Dir(old), 0700) != nil {
		return nil, observationError()
	}
	unlock, err := lockPending(old)
	if err != nil {
		return nil, err
	}
	// The caller holds the email-keyed lock, so this is moveEntry without retaking it.
	if os.Link(old, path) == nil {
		os.Remove(old)
	}
	return unlock, nil
}

// adopt moves an observation and its pending writes saved under the account ID, before /context
// sent the email, to the email key. Move the cache first, so a process that finds the new
// observation also finds the pending writes. Move it file by file, never as one directory: a
// write still in flight under the ID key holds its entry's lock and retires the journal at its
// own path, so that entry must stay until its lock is free. Failures leave the legacy files, as
// a missing observation is safe.
func adopt(legacy, path string) {
	adoptPending(legacy+".cache", path+".cache")
	if _, err := os.Stat(path); !errors.Is(err, os.ErrNotExist) {
		return
	}
	if _, err := os.Stat(legacy); err != nil {
		return
	}
	adoptDigests(legacy+".cache", path+".cache")
	moveFile(legacy, path)
}

// adoptDigests moves the saved card and comment digests. Pending entries move only under their
// locks, in adoptPending.
func adoptDigests(legacy, cache string) {
	filepath.WalkDir(legacy, func(old string, d os.DirEntry, err error) error {
		if err != nil {
			return nil
		}
		if d.IsDir() {
			if d.Name() == "pending" {
				return filepath.SkipDir
			}
			return nil
		}
		if rel, err := filepath.Rel(legacy, old); err == nil {
			moveFile(old, filepath.Join(cache, rel))
		}
		return nil
	})
}

// moveFile never replaces a file already under the email key, as a hard link fails if it exists.
func moveFile(old, path string) {
	if os.MkdirAll(filepath.Dir(path), 0700) == nil && os.Link(old, path) == nil {
		os.Remove(old)
	}
}

// adoptPending moves pending writes left under the ID-keyed cache, whether or not its observation
// remains: a process that read /context before the email arrived can recreate that directory
// after the move and save its journal there. Skip an entry whose lock is held, as its writer is
// still working, and never overwrite an entry already under the email key.
func adoptPending(legacy, cache string) {
	entries, _ := filepath.Glob(filepath.Join(legacy, "*", "pending", "*"))
	for _, old := range entries {
		name := filepath.Base(old)
		if len(name) != 64 || strings.Contains(name, ".") {
			continue
		}
		rel, err := filepath.Rel(legacy, old)
		if err != nil {
			continue
		}
		moveEntry(old, filepath.Join(cache, rel))
	}
}

func moveEntry(old, path string) {
	unlockOld, err := lockPending(old)
	if err != nil {
		return
	}
	defer unlockOld()
	if os.MkdirAll(filepath.Dir(path), 0700) != nil {
		return
	}
	unlock, err := lockPending(path)
	if err != nil {
		return
	}
	defer unlock()
	// A hard link fails if the entry exists, so an existing journal is never replaced.
	if os.Link(old, path) == nil {
		os.Remove(old)
	}
}

func observationError() error {
	return Failure(1, "dataset_cache", "Cannot access the Codaset dataset cache. Check your user cache directory.")
}

// ObservedDataset is empty for a new host, account or session. A missing observation cannot
// authorise a mutation, and neither can one for an older dataset.
func (c *Client) ObservedDataset() (string, error) {
	path, err := c.observationPath()
	if err != nil {
		return "", observationError()
	}
	data, err := os.ReadFile(path)
	if errors.Is(err, os.ErrNotExist) {
		return "", nil
	}
	if err != nil {
		return "", observationError()
	}
	return string(data), nil
}

func (c *Client) datasetDir(dataset string) (string, error) {
	path, err := c.observationPath()
	if err != nil {
		return "", observationError()
	}
	return filepath.Join(path+".cache", fmt.Sprintf("%x", sha256.Sum256([]byte(dataset)))), nil
}

// A retired key can be rejected even when /context reports the current dataset. Require a fresh
// read, but keep unrelated pending writes: only their own definitive responses can retire them.
// A replacement dataset uses a different directory.
func (c *Client) invalidate() {
	old, err := c.ObservedDataset()
	if err != nil || old == "" || old != c.Context.DatasetID {
		return
	}
	if path, err := c.observationPath(); err == nil {
		os.Remove(path)
	}
	if dir, err := c.datasetDir(old); err == nil {
		os.RemoveAll(filepath.Join(dir, "cards"))
		os.RemoveAll(filepath.Join(dir, "comments"))
	}
}

// RememberRead runs only after the entire user-requested read has succeeded. Opening a client or
// resolving a reference for a write must never refresh it.
func (c *Client) RememberRead() (bool, error) {
	old, err := c.ObservedDataset()
	if err != nil || old == c.Context.DatasetID {
		return false, err
	}
	path, err := c.observationPath()
	if err != nil {
		return false, observationError()
	}
	if err := cache(path, c.Context.DatasetID); err != nil {
		return false, err
	}
	if old != "" {
		if dir, err := c.datasetDir(old); err == nil {
			os.RemoveAll(dir)
		}
	}
	return old != "", nil
}

func cache(path, value string) error {
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0700); err != nil {
		return observationError()
	}
	temp, err := os.CreateTemp(dir, ".dataset-*")
	if err != nil {
		return observationError()
	}
	defer os.Remove(temp.Name())
	_, err = temp.WriteString(value)
	if closeErr := temp.Close(); err != nil || closeErr != nil {
		return observationError()
	}
	if err := os.Rename(temp.Name(), path); err != nil {
		return observationError()
	}
	return nil
}

// Store digests, not a second copy of the card. A fresh GET can supply the exact JSON original
// only if it still matches what the user saw, including null.
func (c *Client) cardField(id, field string) (string, error) {
	if !uuid.MatchString(id) {
		return "", invalidResponse()
	}
	root, err := c.datasetDir(c.Context.DatasetID)
	if err != nil {
		return "", err
	}
	return filepath.Join(root, "cards", strings.ToLower(id), field), nil
}

func digest(value any) string {
	data, _ := json.Marshal(value)
	return fmt.Sprintf("%x", sha256.Sum256(data))
}

func (c *Client) RememberCard(card Record, fields ...string) error {
	for _, field := range fields {
		value, ok := card[field]
		if !ok {
			continue
		}
		path, err := c.cardField(card.String("id"), field)
		if err != nil {
			return err
		}
		if err := cache(path, digest(value)); err != nil {
			return err
		}
	}
	return nil
}

func (c *Client) CheckOriginal(card Record, field string) error {
	path, err := c.cardField(card.String("id"), field)
	if err != nil {
		return err
	}
	data, err := os.ReadFile(path)
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return observationError()
	}
	if value, ok := card[field]; !ok || string(data) != digest(value) {
		code := "field_conflict"
		if field == "history_seq" {
			code = "stale_history"
		}
		return Failure(7, code, "Missing or changed "+field+". Read codaset card view "+card.String("id")+" before writing.")
	}
	return nil
}

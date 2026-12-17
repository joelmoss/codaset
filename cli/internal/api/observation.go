package api

import (
	"crypto/sha256"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

func (c *Client) observationPath() (string, error) {
	root, err := os.UserCacheDir()
	if err != nil {
		return "", err
	}
	// A reset recreates the account with a new ID but the same email. Keying on the email keeps
	// the old observation, so the next read reports the change.
	account := c.Context.User.ID
	if email := strings.ToLower(strings.TrimSpace(c.Context.User.Email)); email != "" {
		account = "email:" + email
	}
	key := sha256.Sum256([]byte(c.Context.Host + "\x00" + account))
	return filepath.Join(root, "codaset", fmt.Sprintf("%x.dataset", key)), nil
}

func observationError() error {
	return Failure(1, "dataset_cache", "Cannot access the Codaset dataset cache. Check your user cache directory.")
}

// ObservedDataset is empty for a new host or account. A missing observation cannot authorise a
// mutation, and neither can one for an older dataset.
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

// RememberRead runs only after the entire user-requested read has succeeded.
// Opening a client or resolving a reference for a write must never refresh it.
func (c *Client) RememberRead() (bool, error) {
	old, err := c.ObservedDataset()
	if err != nil || old == c.Context.DatasetID {
		return false, err
	}
	path, err := c.observationPath()
	if err != nil {
		return false, observationError()
	}
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0700); err != nil {
		return false, observationError()
	}
	temp, err := os.CreateTemp(dir, ".dataset-*")
	if err != nil {
		return false, observationError()
	}
	defer os.Remove(temp.Name())
	_, err = temp.WriteString(c.Context.DatasetID)
	if closeErr := temp.Close(); err != nil || closeErr != nil {
		return false, observationError()
	}
	if err := os.Rename(temp.Name(), path); err != nil {
		return false, observationError()
	}
	return old != "", nil
}

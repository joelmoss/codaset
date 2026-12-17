package api

import (
	"os"
	"path/filepath"
	"testing"
)

// An unreadable entry has no key, so an empty reference must never select it.
func TestDiscardPendingRefusesAnEmptyReference(t *testing.T) {
	t.Setenv("HOME", t.TempDir())
	t.Setenv("XDG_CACHE_HOME", filepath.Join(os.Getenv("HOME"), "cache"))
	t.Setenv("CODASET_SESSION", "first")
	c := &Client{label: "cli", Context: Context{Host: "http://127.0.0.1", User: Named{ID: "u"}, DatasetID: "d"}}
	dir, err := c.pendingDir()
	if err != nil {
		t.Fatal(err)
	}
	entry := filepath.Join(dir, "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")
	if err := os.WriteFile(entry, []byte("{"), 0o600); err != nil {
		t.Fatal(err)
	}
	for _, ref := range []string{"", " "} {
		if err := c.DiscardPending(ref); err == nil || err.(*Error).Exit != 2 {
			t.Errorf("%q: %v", ref, err)
		}
	}
	if _, err := os.Stat(entry); err != nil {
		t.Fatal("discarded an unreadable entry for an empty reference")
	}
}

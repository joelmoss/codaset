package api

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"sync"
	"testing"
	"time"

	"github.com/joelmoss/codaset/cli/internal/auth"
)

type keyring struct {
	mu      sync.Mutex
	secrets map[string]string
	err     error
}

func (k *keyring) Get(host string) (string, error) {
	k.mu.Lock()
	defer k.mu.Unlock()
	return k.secrets[host], k.err
}

func (k *keyring) Set(host, secret string) error {
	k.mu.Lock()
	defer k.mu.Unlock()
	k.secrets[host] = secret
	return nil
}

func (k *keyring) Delete(host string) error {
	k.mu.Lock()
	defer k.mu.Unlock()
	delete(k.secrets, host)
	return nil
}

const identity = `{"user":{"id":"u","name":"Ada"},"client":"cli","scopes":["read"],"environment":"test","dataset_id":"d"}`

// codaset accepts only accessToken and renews refresh-0 into it.
func codaset(t *testing.T, accessToken string) (*httptest.Server, *keyring) {
	t.Helper()
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("XDG_CACHE_HOME", filepath.Join(home, "cache"))
	keys := &keyring{secrets: map[string]string{}}
	previous := auth.Keyring
	auth.Keyring = keys
	t.Cleanup(func() { auth.Keyring = previous })
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch r.URL.Path {
		case "/api/v1/context":
			if r.Header.Get("Authorization") != "Bearer "+accessToken {
				w.WriteHeader(http.StatusUnauthorized)
				fmt.Fprint(w, `{"error":{"code":"unauthorized","message":"Invalid token."}}`)
				return
			}
			fmt.Fprint(w, identity)
		case "/oauth/token":
			if r.FormValue("refresh_token") != "refresh-0" {
				w.WriteHeader(http.StatusBadRequest)
				fmt.Fprint(w, `{"error":"invalid_grant"}`)
				return
			}
			fmt.Fprintf(w, `{"access_token":%q,"token_type":"Bearer","expires_in":7200,"refresh_token":"refresh-1"}`, accessToken)
		default:
			t.Errorf("unexpected %s", r.URL)
		}
	}))
	t.Cleanup(server.Close)
	t.Setenv("CODASET_HOST", server.URL)
	t.Setenv("CODASET_TOKEN", "")
	return server, keys
}

func seed(keys *keyring, host, access, refresh string) {
	data, _ := json.Marshal(map[string]any{"access_token": access, "refresh_token": refresh, "expiry": time.Now().Add(time.Hour)})
	keys.secrets[host] = string(data)
}

func TestARejectedStoredTokenIsRenewedOnce(t *testing.T) {
	server, keys := codaset(t, "access-1")
	seed(keys, server.URL, "revoked-early", "refresh-0")
	c, err := Open(t.Context(), "cli")
	if err != nil {
		t.Fatal(err)
	}
	if c.token != "access-1" || c.Context.User.Name != "Ada" {
		t.Fatalf("%q %+v", c.token, c.Context)
	}
	// A token rejected again after renewal is final, without another refresh.
	c.token = "revoked-again"
	if err := c.get(t.Context(), "context", nil, &c.Context); err == nil || err.(*Error).Exit != 3 {
		t.Fatalf("got %v", err)
	}
}

// Another terminal logging in between the request and its renewal must not switch the request
// to that account.
func TestARejectedTokenIsNotRetriedAsAReplacementLogin(t *testing.T) {
	server, keys := codaset(t, "access-1")
	seed(keys, server.URL, "access-1", "refresh-0")
	c, err := Open(t.Context(), "cli")
	if err != nil {
		t.Fatal(err)
	}
	data, _ := json.Marshal(map[string]any{"login": "someone-else", "access_token": "access-1", "refresh_token": "refresh-0", "expiry": time.Now().Add(time.Hour)})
	keys.secrets[server.URL] = string(data)
	c.token = "revoked"
	err = c.get(t.Context(), "context", nil, &c.Context)
	var failure *Error
	if !errors.As(err, &failure) || failure.Exit != 3 || failure.Code != "sign_in_changed" || c.token != "revoked" {
		t.Fatalf("got %v, token %q", err, c.token)
	}
	if keys.secrets[server.URL] != string(data) {
		t.Fatal("the replacement sign-in changed")
	}
}

func TestTheEnvironmentTokenTakesPrecedenceOverTheStoredSignIn(t *testing.T) {
	_, keys := codaset(t, "from-env")
	keys.err = errors.New("keyring must not be read")
	t.Setenv("CODASET_TOKEN", "from-env")
	c, err := Open(t.Context(), "cli")
	if err != nil || c.session != nil {
		t.Fatalf("%v %+v", err, c)
	}
	if _, err := OpenSignedIn(t.Context(), "cli"); err == nil || err.(*Error).Code != "keyring" {
		t.Fatalf("signed in: %v", err)
	}
}

func TestWithoutASignInCommandsAskToLogIn(t *testing.T) {
	server, keys := codaset(t, "access-1")
	seed(keys, "https://other.example", "access-1", "refresh-0")
	_, err := Open(t.Context(), "cli")
	var failure *Error
	if !errors.As(err, &failure) || failure.Exit != 3 || failure.Code != "missing_token" || failure.Message != "Not signed in to "+server.URL+"." {
		t.Fatalf("got %v", err)
	}
}

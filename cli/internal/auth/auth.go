// Package auth signs the CLI in to Codaset with OAuth and keeps the credential in the system
// keyring, one entry per host.
package auth

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"time"

	"github.com/zalando/go-keyring"
)

const (
	// ClientID is the public OAuth client. It has no secret; PKCE protects the exchange.
	ClientID = "codaset-cli"
	scope    = "read cards:write comments:write"
	service  = "codaset"
	// skew renews an access token this long before it expires, so a request does not race it.
	skew = time.Minute
)

var (
	ErrSignedOut   = errors.New("not signed in")
	ErrSignInEnded = errors.New("sign-in ended")
	// ErrSignInChanged means another login replaced the sign-in a session was opened with, so
	// its requests must not continue as whoever signed in since.
	ErrSignInChanged = errors.New("sign-in changed")
	ErrDenied        = errors.New("sign-in not approved")
	ErrTimeout       = errors.New("sign-in timed out")
	ErrKeyring       = errors.New("keyring unavailable")
	ErrLock          = errors.New("lock unavailable")
	ErrNetwork       = errors.New("network")
	ErrUnexpected    = errors.New("unexpected response")
	ErrRevoke        = errors.New("revocation not confirmed")
)

// Store keeps one secret per host. Get returns "" when nothing is stored, and Delete of a
// missing entry succeeds.
type Store interface {
	Get(host string) (string, error)
	Set(host, secret string) error
	Delete(host string) error
}

type systemKeyring struct{}

func (systemKeyring) Get(host string) (string, error) {
	secret, err := keyring.Get(service, host)
	if errors.Is(err, keyring.ErrNotFound) {
		return "", nil
	}
	return secret, err
}

// Set passes the secret on stdin on macOS and over D-Bus on Linux, never on a command line.
func (systemKeyring) Set(host, secret string) error { return keyring.Set(service, host, secret) }

func (systemKeyring) Delete(host string) error {
	if err := keyring.Delete(service, host); err != nil && !errors.Is(err, keyring.ErrNotFound) {
		return err
	}
	return nil
}

// Keyring is the credential store. Tests replace it.
var Keyring Store = systemKeyring{}

// HTTP sends token and revocation requests. Credentials must not follow a redirect.
var HTTP = &http.Client{
	Timeout:       30 * time.Second,
	CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
}

// Resource names the API that tokens are issued for (RFC 8707).
func Resource(host string) string { return host + "/api/v1" }

type credential struct {
	// Login identifies one local login and survives refreshes, so a rotation can be told apart
	// from a replacement login. Credentials saved before it existed have none.
	Login        string    `json:"login,omitempty"`
	AccessToken  string    `json:"access_token"`
	RefreshToken string    `json:"refresh_token,omitempty"`
	Expiry       time.Time `json:"expiry,omitzero"`
}

func (c credential) fresh() bool { return c.Expiry.IsZero() || time.Until(c.Expiry) > skew }

func load(host string) (credential, error) {
	secret, err := Keyring.Get(host)
	if err != nil {
		return credential{}, fmt.Errorf("%w: %v", ErrKeyring, err)
	}
	var c credential
	if secret == "" || json.Unmarshal([]byte(secret), &c) != nil || c.AccessToken == "" {
		return credential{}, ErrSignedOut
	}
	return c, nil
}

func save(host string, c credential) error {
	data, err := json.Marshal(c)
	if err == nil {
		err = Keyring.Set(host, string(data))
	}
	if err != nil {
		return fmt.Errorf("%w: %v", ErrKeyring, err)
	}
	return nil
}

func forget(host string) error {
	if err := Keyring.Delete(host); err != nil {
		return fmt.Errorf("%w: %v", ErrKeyring, err)
	}
	return nil
}

// Session is the stored sign-in for one host.
type Session struct {
	host string
	cred credential
}

// Open loads the stored sign-in for host, renewing its access token first when it is about to
// expire. It never prompts; with nothing stored it returns ErrSignedOut.
func Open(ctx context.Context, host string) (*Session, error) {
	c, err := load(host)
	if err != nil {
		return nil, err
	}
	s := &Session{host: host, cred: c}
	if !c.fresh() {
		if err := s.Renew(ctx); err != nil {
			return nil, err
		}
	}
	return s, nil
}

func (s *Session) Token() string { return s.cred.AccessToken }

// Renew replaces the access token after it expires or Codaset rejects it. Refresh tokens rotate,
// so processes take turns: the first to hold the lock refreshes and saves, and the others adopt
// what it saved instead of spending the refresh token again. When a different login has replaced
// the session's sign-in, or removed it, Renew fails and leaves the stored sign-in alone, since the
// session's requests were meant for the account it was opened with.
func (s *Session) Renew(ctx context.Context) error {
	unlock, err := lock(ctx, s.host)
	if err != nil {
		return err
	}
	defer unlock()
	stored, err := load(s.host)
	if errors.Is(err, ErrSignedOut) {
		return ErrSignInEnded
	}
	if err != nil {
		return err
	}
	if stored.Login != s.cred.Login {
		return ErrSignInChanged
	}
	if stored.AccessToken != s.cred.AccessToken && stored.fresh() {
		s.cred = stored
		return nil
	}
	if stored.RefreshToken == "" {
		if err := forget(s.host); err != nil {
			return err
		}
		return ErrSignInEnded
	}
	next, err := refresh(ctx, s.host, stored.RefreshToken)
	next.Login = stored.Login
	if errors.Is(err, ErrSignInEnded) {
		if err := forget(s.host); err != nil {
			return err
		}
	}
	if err != nil {
		return err
	}
	if err := save(s.host, next); err != nil {
		return err
	}
	s.cred = next
	return nil
}

type tokenResponse struct {
	AccessToken  string `json:"access_token"`
	TokenType    string `json:"token_type"`
	RefreshToken string `json:"refresh_token"`
	ExpiresIn    int64  `json:"expires_in"`
	Error        string `json:"error"`
}

func refresh(ctx context.Context, host, token string) (credential, error) {
	res, err := post(ctx, host+"/oauth/token", url.Values{
		"grant_type": {"refresh_token"}, "refresh_token": {token},
		"client_id": {ClientID}, "resource": {Resource(host)},
	})
	if err != nil {
		return credential{}, err
	}
	defer res.Body.Close()
	var body tokenResponse
	decoded := json.NewDecoder(io.LimitReader(res.Body, 1<<20)).Decode(&body) == nil
	switch {
	case (res.StatusCode == http.StatusBadRequest || res.StatusCode == http.StatusUnauthorized) && body.Error == "invalid_grant":
		return credential{}, ErrSignInEnded
	case res.StatusCode >= 500 || res.StatusCode == http.StatusTooManyRequests:
		return credential{}, fmt.Errorf("%w: %s", ErrNetwork, res.Status)
	case res.StatusCode != http.StatusOK || !decoded || body.AccessToken == "" || !strings.EqualFold(body.TokenType, "bearer"):
		return credential{}, fmt.Errorf("%w: %s", ErrUnexpected, res.Status)
	}
	next := credential{AccessToken: body.AccessToken, RefreshToken: body.RefreshToken}
	if next.RefreshToken == "" {
		next.RefreshToken = token
	}
	if body.ExpiresIn > 0 {
		next.Expiry = time.Now().Add(time.Duration(body.ExpiresIn) * time.Second)
	}
	return next, nil
}

func post(ctx context.Context, endpoint string, form url.Values) (*http.Response, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, strings.NewReader(form.Encode()))
	if err != nil {
		return nil, fmt.Errorf("%w: %v", ErrUnexpected, err)
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	req.Header.Set("Accept", "application/json")
	res, err := HTTP.Do(req)
	if err != nil {
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		return nil, fmt.Errorf("%w: %v", ErrNetwork, err)
	}
	return res, nil
}

// Logout revokes and forgets the stored sign-in for host, and reports whether there was one.
// The local entry is removed even when Codaset does not confirm the revocation.
func Logout(ctx context.Context, host string) (bool, error) {
	unlock, err := lock(ctx, host)
	if err != nil {
		return false, err
	}
	defer unlock()
	c, err := load(host)
	if errors.Is(err, ErrSignedOut) {
		// Clears an unreadable entry, if any.
		return false, forget(host)
	}
	if err != nil {
		return false, err
	}
	revoked := revoke(ctx, host, c)
	if err := forget(host); err != nil {
		return true, err
	}
	return true, revoked
}

// revoke ends the grant on Codaset. Revoking the refresh token also revokes its access token.
func revoke(ctx context.Context, host string, c credential) error {
	form := url.Values{"client_id": {ClientID}, "token": {c.RefreshToken}, "token_type_hint": {"refresh_token"}}
	if c.RefreshToken == "" {
		form.Set("token", c.AccessToken)
		form.Set("token_type_hint", "access_token")
	}
	res, err := post(ctx, host+"/oauth/revoke", form)
	if err != nil {
		return fmt.Errorf("%w: %v", ErrRevoke, err)
	}
	res.Body.Close()
	if res.StatusCode != http.StatusOK {
		return fmt.Errorf("%w: %s", ErrRevoke, res.Status)
	}
	return nil
}

// lock serialises changes to one host's stored sign-in across CLI processes.
func lock(ctx context.Context, host string) (func(), error) {
	root, err := os.UserCacheDir()
	if err != nil {
		return nil, fmt.Errorf("%w: %v", ErrLock, err)
	}
	dir := filepath.Join(root, "codaset")
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, fmt.Errorf("%w: %v", ErrLock, err)
	}
	sum := sha256.Sum256([]byte(host))
	f, err := os.OpenFile(filepath.Join(dir, "auth-"+hex.EncodeToString(sum[:8])+".lock"), os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		return nil, fmt.Errorf("%w: %v", ErrLock, err)
	}
	fd := int(f.Fd())
	for {
		err := syscall.Flock(fd, syscall.LOCK_EX|syscall.LOCK_NB)
		if err == nil {
			return func() {
				syscall.Flock(fd, syscall.LOCK_UN)
				f.Close()
			}, nil
		}
		if !errors.Is(err, syscall.EWOULDBLOCK) && !errors.Is(err, syscall.EINTR) {
			f.Close()
			return nil, fmt.Errorf("%w: %v", ErrLock, err)
		}
		select {
		case <-ctx.Done():
			f.Close()
			return nil, ctx.Err()
		case <-time.After(20 * time.Millisecond):
		}
	}
}

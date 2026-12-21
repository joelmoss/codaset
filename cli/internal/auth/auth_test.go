package auth

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

// memoryKeyring stands in for the system keyring.
type memoryKeyring struct {
	mu      sync.Mutex
	secrets map[string]string
}

func (k *memoryKeyring) Get(host string) (string, error) {
	k.mu.Lock()
	defer k.mu.Unlock()
	return k.secrets[host], nil
}

func (k *memoryKeyring) Set(host, secret string) error {
	k.mu.Lock()
	defer k.mu.Unlock()
	k.secrets[host] = secret
	return nil
}

func (k *memoryKeyring) Delete(host string) error {
	k.mu.Lock()
	defer k.mu.Unlock()
	delete(k.secrets, host)
	return nil
}

func (k *memoryKeyring) stored(t *testing.T, host string) credential {
	t.Helper()
	secret, _ := k.Get(host)
	var c credential
	if secret != "" {
		if err := json.Unmarshal([]byte(secret), &c); err != nil {
			t.Fatal(err)
		}
	}
	return c
}

func (k *memoryKeyring) seed(t *testing.T, host string, c credential) {
	t.Helper()
	data, _ := json.Marshal(c)
	k.Set(host, string(data))
}

// issuer is a fake Codaset authorization server.
type issuer struct {
	t      *testing.T
	host   string
	mu     sync.Mutex
	deny   bool
	delay  time.Duration
	issued int
	// refresh is the only refresh token the issuer still accepts.
	refresh, challenge, redirect string
	refreshes                    int
	revoked                      []url.Values
}

func setup(t *testing.T) (*issuer, *memoryKeyring) {
	t.Helper()
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("XDG_CACHE_HOME", filepath.Join(home, "cache"))
	keys := &memoryKeyring{secrets: map[string]string{}}
	previous := Keyring
	Keyring = keys
	t.Cleanup(func() { Keyring = previous })
	is := &issuer{t: t}
	server := httptest.NewServer(http.HandlerFunc(is.serve))
	t.Cleanup(server.Close)
	is.host = server.URL
	return is, keys
}

func (is *issuer) serve(w http.ResponseWriter, r *http.Request) {
	t := is.t
	is.mu.Lock()
	defer is.mu.Unlock()
	switch r.Method + " " + r.URL.Path {
	case "GET /oauth/authorize":
		q := r.URL.Query()
		redirect, err := url.Parse(q.Get("redirect_uri"))
		if err != nil || redirect.Scheme != "http" || redirect.Hostname() != "127.0.0.1" || redirect.Port() == "" || redirect.Path != "/callback" {
			t.Errorf("redirect_uri %q", q.Get("redirect_uri"))
		}
		if q.Get("client_id") != ClientID || q.Get("response_type") != "code" || q.Get("code_challenge_method") != "S256" ||
			q.Get("code_challenge") == "" || q.Get("state") == "" || q.Get("resource") != is.host+"/api/v1" ||
			q.Get("scope") != "read cards:write comments:write" || q.Has("client_secret") {
			t.Errorf("authorize query %v", q)
		}
		is.challenge, is.redirect = q.Get("code_challenge"), q.Get("redirect_uri")
		back := url.Values{"state": {q.Get("state")}}
		if is.deny {
			back.Set("error", "access_denied")
		} else {
			back.Set("code", "the-code")
		}
		http.Redirect(w, r, is.redirect+"?"+back.Encode(), http.StatusFound)
	case "POST /oauth/token":
		r.ParseForm()
		f := r.PostForm
		if f.Get("client_id") != ClientID || f.Has("client_secret") || r.Header.Get("Authorization") != "" || f.Get("resource") != is.host+"/api/v1" {
			t.Errorf("token form %v", f)
		}
		switch f.Get("grant_type") {
		case "authorization_code":
			sum := sha256.Sum256([]byte(f.Get("code_verifier")))
			if f.Get("code") != "the-code" || f.Get("redirect_uri") != is.redirect || base64.RawURLEncoding.EncodeToString(sum[:]) != is.challenge {
				t.Errorf("code exchange %v", f)
			}
		case "refresh_token":
			is.refreshes++
			time.Sleep(is.delay)
			if f.Get("refresh_token") != is.refresh {
				w.Header().Set("Content-Type", "application/json")
				w.WriteHeader(http.StatusBadRequest)
				fmt.Fprint(w, `{"error":"invalid_grant"}`)
				return
			}
		default:
			t.Errorf("grant %q", f.Get("grant_type"))
		}
		is.issued++
		is.refresh = fmt.Sprintf("refresh-%d", is.issued)
		w.Header().Set("Content-Type", "application/json")
		fmt.Fprintf(w, `{"access_token":"access-%d","token_type":"Bearer","expires_in":7200,"refresh_token":%q}`, is.issued, is.refresh)
	case "POST /oauth/revoke":
		r.ParseForm()
		is.revoked = append(is.revoked, r.PostForm)
	default:
		t.Errorf("unexpected %s %s", r.Method, r.URL)
		http.NotFound(w, r)
	}
}

// browser follows the authorization URL like a signed-in user who approves.
func browser(t *testing.T, want string) func(string) error {
	return func(authURL string) error {
		res, err := http.Get(authURL)
		if err != nil {
			t.Error(err)
			return err
		}
		defer res.Body.Close()
		body, _ := io.ReadAll(res.Body)
		if res.Header.Get("Content-Type") != "text/html; charset=utf-8" || !strings.Contains(string(body), want) {
			t.Errorf("callback page %q", body)
		}
		return nil
	}
}

func TestLoginStoresTheCredentialForItsHostOnly(t *testing.T) {
	is, keys := setup(t)
	keys.seed(t, "https://other.example", credential{AccessToken: "other"})
	var notice strings.Builder
	if err := Login(t.Context(), is.host, browser(t, "return to your terminal"), &notice); err != nil {
		t.Fatal(err)
	}
	got := keys.stored(t, is.host)
	if got.AccessToken != "access-1" || got.RefreshToken != "refresh-1" || time.Until(got.Expiry) < time.Hour {
		t.Fatalf("stored %+v", got)
	}
	if keys.stored(t, "https://other.example").AccessToken != "other" {
		t.Fatal("another host's sign-in changed")
	}
	if !strings.Contains(notice.String(), is.host+"/oauth/authorize?") {
		t.Errorf("notice %q", notice.String())
	}
	// Signing in again ends the earlier grant.
	if err := Login(t.Context(), is.host, browser(t, "return to your terminal"), io.Discard); err != nil {
		t.Fatal(err)
	}
	if keys.stored(t, is.host).RefreshToken != "refresh-2" || len(is.revoked) != 1 || is.revoked[0].Get("token") != "refresh-1" {
		t.Fatalf("relogin: %+v %v", keys.stored(t, is.host), is.revoked)
	}
	if keys.stored(t, is.host).Login == "" || keys.stored(t, is.host).Login == got.Login {
		t.Fatalf("logins %q %q", got.Login, keys.stored(t, is.host).Login)
	}
}

// The browser may still be reading the page when Login has its answer; it must get all of it.
func TestTheCallbackPageReachesTheBrowserAfterARefusal(t *testing.T) {
	is, _ := setup(t)
	is.deny = true
	pages := make(chan string, 1)
	open := func(authURL string) error {
		go func() {
			res, err := http.Get(authURL)
			if err != nil {
				pages <- err.Error()
				return
			}
			defer res.Body.Close()
			body, err := io.ReadAll(res.Body)
			if err != nil {
				pages <- err.Error()
				return
			}
			pages <- string(body)
		}()
		return nil
	}
	if err := Login(t.Context(), is.host, open, io.Discard); !errors.Is(err, ErrDenied) {
		t.Fatalf("got %v", err)
	}
	select {
	case page := <-pages:
		if !strings.Contains(page, "Access denied") || !strings.HasSuffix(strings.TrimSpace(page), "</html>") {
			t.Fatalf("page %q", page)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("the browser never got the page")
	}
}

func TestLoginIgnoresCallbacksWithTheWrongState(t *testing.T) {
	is, keys := setup(t)
	approve := browser(t, "return to your terminal")
	open := func(authURL string) error {
		u, _ := url.Parse(authURL)
		forged := u.Query().Get("redirect_uri") + "?code=forged&state=guess"
		res, err := http.Get(forged)
		if err != nil {
			t.Error(err)
			return approve(authURL)
		}
		defer res.Body.Close()
		body, _ := io.ReadAll(res.Body)
		if res.StatusCode != http.StatusBadRequest || !strings.Contains(string(body), "latest Codaset sign-in link") {
			t.Errorf("forged callback: %d %s", res.StatusCode, body)
		}
		return approve(authURL)
	}
	if err := Login(t.Context(), is.host, open, io.Discard); err != nil {
		t.Fatal(err)
	}
	if keys.stored(t, is.host).AccessToken != "access-1" {
		t.Fatal("not stored")
	}
}

func TestIncompleteCallbackOffersRetryWithoutEchoingTheURL(t *testing.T) {
	results := make(chan callback, 1)
	req := httptest.NewRequest(http.MethodGet, "/callback?state=private-state&error_description=private-detail", nil)
	res := httptest.NewRecorder()
	callbackHandler("private-state", results).ServeHTTP(res, req)
	body := res.Body.String()
	if !strings.Contains(body, "codaset auth login") || strings.Contains(body, "private-") {
		t.Fatalf("incomplete callback: %s", body)
	}
	select {
	case got := <-results:
		if got.err != "invalid_request" {
			t.Fatalf("callback: %+v", got)
		}
	default:
		t.Fatal("terminal left waiting after an incomplete response")
	}
}

func TestLoginRefusedOrAbandonedStoresNothing(t *testing.T) {
	is, keys := setup(t)
	is.deny = true
	if err := Login(t.Context(), is.host, browser(t, "Access denied"), io.Discard); !errors.Is(err, ErrDenied) {
		t.Fatalf("denied: %v", err)
	}
	previous := LoginTimeout
	LoginTimeout = 50 * time.Millisecond
	t.Cleanup(func() { LoginTimeout = previous })
	if err := Login(t.Context(), is.host, func(string) error { return errors.New("no browser") }, io.Discard); !errors.Is(err, ErrTimeout) {
		t.Fatalf("abandoned: %v", err)
	}
	if len(keys.secrets) != 0 {
		t.Fatal("stored a credential")
	}
}

func TestOpenRenewsAnExpiringTokenAndRotatesTheRefreshToken(t *testing.T) {
	is, keys := setup(t)
	is.refresh = "refresh-0"
	keys.seed(t, is.host, credential{AccessToken: "access-0", RefreshToken: "refresh-0", Expiry: time.Now().Add(10 * time.Second)})
	s, err := Open(t.Context(), is.host)
	if err != nil {
		t.Fatal(err)
	}
	if s.Token() != "access-1" || keys.stored(t, is.host).RefreshToken != "refresh-1" {
		t.Fatalf("token %q stored %+v", s.Token(), keys.stored(t, is.host))
	}
	// A fresh token is used as stored.
	if s, err := Open(t.Context(), is.host); err != nil || s.Token() != "access-1" || is.refreshes != 1 {
		t.Fatalf("fresh: %v %d", err, is.refreshes)
	}
}

// Without serialisation, a second renewal would spend the rotated refresh token and sign out.
func TestConcurrentRenewalsShareOneRotation(t *testing.T) {
	is, keys := setup(t)
	is.refresh, is.delay = "refresh-0", 30*time.Millisecond
	keys.seed(t, is.host, credential{AccessToken: "access-0", RefreshToken: "refresh-0", Expiry: time.Now().Add(-time.Minute)})
	tokens := make([]string, 6)
	var wg sync.WaitGroup
	for i := range tokens {
		wg.Go(func() {
			s, err := Open(t.Context(), is.host)
			if err != nil {
				t.Error(err)
				return
			}
			tokens[i] = s.Token()
		})
	}
	wg.Wait()
	for _, token := range tokens {
		if token != "access-1" {
			t.Fatalf("tokens %v", tokens)
		}
	}
	if is.refreshes != 1 {
		t.Fatalf("%d refreshes", is.refreshes)
	}
}

func TestRenewAfterRejectionAdoptsAnotherProcessesRotation(t *testing.T) {
	is, keys := setup(t)
	is.refresh = "refresh-0"
	keys.seed(t, is.host, credential{AccessToken: "access-0", RefreshToken: "refresh-0", Expiry: time.Now().Add(time.Hour)})
	first, _ := Open(t.Context(), is.host)
	second, _ := Open(t.Context(), is.host)
	if err := first.Renew(t.Context()); err != nil || first.Token() != "access-1" {
		t.Fatalf("first: %v %q", err, first.Token())
	}
	if err := second.Renew(t.Context()); err != nil || second.Token() != "access-1" || is.refreshes != 1 {
		t.Fatalf("second: %v %q %d", err, second.Token(), is.refreshes)
	}
	// Renewing the token just adopted means Codaset rejected it, so it refreshes again.
	if err := second.Renew(t.Context()); err != nil || second.Token() != "access-2" {
		t.Fatalf("rejected: %v %q", err, second.Token())
	}
}

func TestRenewKeepsTheLoginThroughRotation(t *testing.T) {
	is, keys := setup(t)
	is.refresh = "refresh-0"
	keys.seed(t, is.host, credential{Login: "mine", AccessToken: "access-0", RefreshToken: "refresh-0", Expiry: time.Now().Add(time.Hour)})
	first, _ := Open(t.Context(), is.host)
	second, _ := Open(t.Context(), is.host)
	if err := first.Renew(t.Context()); err != nil || keys.stored(t, is.host).Login != "mine" {
		t.Fatalf("first: %v %+v", err, keys.stored(t, is.host))
	}
	if err := second.Renew(t.Context()); err != nil || second.Token() != "access-1" || is.refreshes != 1 {
		t.Fatalf("second: %v %q %d", err, second.Token(), is.refreshes)
	}
}

// A credential saved before logins were identified still renews.
func TestRenewKeepsAnUnidentifiedCredentialWorking(t *testing.T) {
	is, keys := setup(t)
	is.refresh = "refresh-0"
	keys.seed(t, is.host, credential{AccessToken: "access-0", RefreshToken: "refresh-0", Expiry: time.Now().Add(time.Hour)})
	s, _ := Open(t.Context(), is.host)
	if err := s.Renew(t.Context()); err != nil || s.Token() != "access-1" {
		t.Fatalf("%v %q", err, s.Token())
	}
}

func TestRenewRefusesASignInReplacedByAnotherLogin(t *testing.T) {
	for name, old := range map[string]string{"identified": "mine", "unidentified": ""} {
		t.Run(name, func(t *testing.T) {
			is, keys := setup(t)
			is.refresh = "refresh-0"
			keys.seed(t, is.host, credential{Login: old, AccessToken: "access-0", RefreshToken: "refresh-0", Expiry: time.Now().Add(time.Hour)})
			s, _ := Open(t.Context(), is.host)
			replacement := credential{Login: "theirs", AccessToken: "access-9", RefreshToken: "refresh-0", Expiry: time.Now().Add(time.Hour)}
			keys.seed(t, is.host, replacement)
			if err := s.Renew(t.Context()); !errors.Is(err, ErrSignInChanged) || s.Token() != "access-0" {
				t.Fatalf("%v %q", err, s.Token())
			}
			if got := keys.stored(t, is.host); got.Login != "theirs" || got.AccessToken != "access-9" || is.refreshes != 0 {
				t.Fatalf("stored %+v, %d refreshes", keys.stored(t, is.host), is.refreshes)
			}
		})
	}
}

func TestRenewAfterLogoutEndsTheSignIn(t *testing.T) {
	is, keys := setup(t)
	keys.seed(t, is.host, credential{Login: "mine", AccessToken: "access-0", RefreshToken: "refresh-0", Expiry: time.Now().Add(time.Hour)})
	s, _ := Open(t.Context(), is.host)
	keys.Delete(is.host)
	if err := s.Renew(t.Context()); !errors.Is(err, ErrSignInEnded) || is.refreshes != 0 {
		t.Fatalf("%v %d", err, is.refreshes)
	}
}

func TestARevokedRefreshTokenEndsTheSignIn(t *testing.T) {
	is, keys := setup(t)
	is.refresh = "refresh-elsewhere"
	keys.seed(t, is.host, credential{AccessToken: "access-0", RefreshToken: "refresh-0", Expiry: time.Now().Add(-time.Minute)})
	if _, err := Open(t.Context(), is.host); !errors.Is(err, ErrSignInEnded) {
		t.Fatalf("got %v", err)
	}
	if _, err := Open(t.Context(), is.host); !errors.Is(err, ErrSignedOut) {
		t.Fatalf("after: %v", err)
	}
}

func TestLogoutRevokesAndForgetsOnlyThatHost(t *testing.T) {
	is, keys := setup(t)
	keys.seed(t, is.host, credential{AccessToken: "access-0", RefreshToken: "refresh-0"})
	keys.seed(t, "https://other.example", credential{AccessToken: "other"})
	stored, err := Logout(context.Background(), is.host)
	if err != nil || !stored {
		t.Fatalf("%v %v", stored, err)
	}
	want := url.Values{"client_id": {ClientID}, "token": {"refresh-0"}, "token_type_hint": {"refresh_token"}}
	if len(is.revoked) != 1 || is.revoked[0].Encode() != want.Encode() {
		t.Fatalf("revoked %v", is.revoked)
	}
	if keys.stored(t, is.host).AccessToken != "" || keys.stored(t, "https://other.example").AccessToken != "other" {
		t.Fatal("wrong entries removed")
	}
	if stored, err := Logout(context.Background(), is.host); err != nil || stored {
		t.Fatalf("again: %v %v", stored, err)
	}
}

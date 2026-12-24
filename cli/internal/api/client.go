// Package api shares Codaset v1 requests and dataset boundaries between CLI and MCP.
package api

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/url"
	"os"
	"strings"
	"time"

	"github.com/joelmoss/codaset/cli/internal/auth"
)

type Named struct {
	ID   string `json:"id"`
	Name string `json:"name"`
	// Email identifies the account across a reset, which recreates users with new IDs.
	Email string `json:"email,omitempty"`
}

type Context struct {
	Host        string   `json:"host"`
	User        Named    `json:"user"`
	Client      string   `json:"client"`
	Scopes      []string `json:"scopes"`
	Environment string   `json:"environment"`
	Disposable  bool     `json:"disposable"`
	DatasetID   string   `json:"dataset_id"`
	ImportedAt  string   `json:"imported_at"`
	Categories  []string `json:"categories"`
}

type Client struct {
	Context      Context
	token, label string
	// session is the stored sign-in, or nil when CODASET_TOKEN supplies the credential.
	session *auth.Session
	// renewed is set once a rejected token has been renewed, so a second rejection is final.
	renewed bool
}

var transport = &http.Client{
	Timeout:       30 * time.Second,
	CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
}

// Host returns the Codaset origin from CODASET_HOST, which defaults to https://codaset.app.
func Host() (string, error) {
	host := strings.TrimRight(os.Getenv("CODASET_HOST"), "/")
	if host == "" {
		host = "https://codaset.app"
	}
	u, err := url.Parse(host)
	if err != nil || u.Hostname() == "" || u.User != nil || u.Path != "" ||
		u.RawQuery != "" || u.Fragment != "" || (u.Scheme != "https" && !(u.Scheme == "http" && loopback(u.Hostname()))) {
		return "", Invalid("Set CODASET_HOST to a Codaset HTTPS origin. Plain HTTP is only for localhost.")
	}
	return host, nil
}

// Open a client for one command or tool invocation. All subsequent reads must agree
// with this context, including name lookups and later pages. An explicit CODASET_TOKEN
// takes precedence over the sign-in stored for the host.
func Open(ctx context.Context, label string) (*Client, error) {
	if token := os.Getenv("CODASET_TOKEN"); strings.TrimSpace(token) != "" {
		host, err := Host()
		if err != nil {
			return nil, err
		}
		return open(ctx, &Client{token: token, label: label}, host)
	}
	return OpenSignedIn(ctx, label)
}

// OpenSignedIn opens a client with the sign-in stored for the host, ignoring CODASET_TOKEN.
func OpenSignedIn(ctx context.Context, label string) (*Client, error) {
	host, err := Host()
	if err != nil {
		return nil, err
	}
	session, err := auth.Open(ctx, host)
	if err != nil {
		return nil, AuthFailure(err, host)
	}
	return open(ctx, &Client{token: session.Token(), label: label, session: session}, host)
}

// AuthFailure explains a sign-in problem from package auth.
func AuthFailure(err error, host string) *Error {
	var failure *Error
	switch {
	case errors.As(err, &failure):
		return failure
	case errors.Is(err, context.Canceled), errors.Is(err, context.DeadlineExceeded):
		return Interrupted(err)
	case errors.Is(err, auth.ErrSignedOut):
		return Failure(3, "missing_token", "Not signed in to "+host+".")
	case errors.Is(err, auth.ErrSignInChanged):
		e := Failure(3, "sign_in_changed", "The sign-in to "+host+" changed while this command ran, so it stopped.")
		e.Next = "Run the command again to use the current sign-in."
		return e
	case errors.Is(err, auth.ErrSignInEnded):
		return Failure(3, "signed_out", "Your sign-in to "+host+" has ended.")
	case errors.Is(err, auth.ErrDenied):
		return Failure(3, "sign_in_refused", "Codaset did not approve the sign-in.")
	case errors.Is(err, auth.ErrTimeout):
		return Failure(8, "sign_in_timeout", "The browser did not return to the CLI in time.")
	case errors.Is(err, auth.ErrKeyring):
		e := Failure(1, "keyring", "Could not use the system keyring.")
		e.Next = "Unlock the keyring and retry, or set CODASET_TOKEN."
		return e
	case errors.Is(err, auth.ErrLock):
		e := Failure(1, "auth_lock", "Could not lock the sign-in in the user cache directory.")
		e.Next = "Check that the user cache directory is writable."
		return e
	case errors.Is(err, auth.ErrNetwork):
		return Failure(8, "network", "Could not reach Codaset to sign in.")
	case errors.Is(err, auth.ErrRevoke):
		e := Failure(1, "revoke_unconfirmed", "Removed the sign-in from this computer, but Codaset did not confirm it was revoked.")
		e.Next = "Revoke the CLI's access from your Codaset account if it may still be in use."
		return e
	default:
		return invalidResponse()
	}
}

func open(ctx context.Context, c *Client, host string) (*Client, error) {
	c.Context.Host = host
	if err := c.get(ctx, "context", nil, &c.Context); err != nil {
		return nil, err
	}
	if c.Context.DatasetID == "" || c.Context.User.ID == "" || c.Context.Environment == "" {
		return nil, invalidResponse()
	}
	c.Context.Host = host
	return c, nil
}

// The bearer token must never cross a network in clear text.
func loopback(host string) bool {
	return host == "localhost" || host == "127.0.0.1" || host == "::1"
}

func (c *Client) get(ctx context.Context, path string, query url.Values, target any) error {
	return c.request(ctx, http.MethodGet, path, query, "", nil, target)
}

func (c *Client) request(ctx context.Context, method, path string, query url.Values, key string, body []byte, target any) error {
	req, err := http.NewRequestWithContext(ctx, method, c.Context.Host+"/api/v1/"+path, bytes.NewReader(body))
	if err != nil {
		return Invalid("Check CODASET_HOST.")
	}
	req.URL.RawQuery = query.Encode()
	req.Header.Set("Accept", "application/json")
	req.Header.Set("Authorization", "Bearer "+c.token)
	req.Header.Set("X-Codaset-Client", c.label)
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if key != "" {
		// A lost response needs an explicit retry, even with an idempotency key.
		req.GetBody = nil
		req.Header.Set("Idempotency-Key", key)
	}
	res, err := transport.Do(req)
	if err != nil {
		return Failure(8, "network", "Could not reach Codaset.")
	}
	defer res.Body.Close()
	// A rejected token was not acted on, so renewing the stored sign-in and retrying once is safe.
	if res.StatusCode == http.StatusUnauthorized && c.session != nil && !c.renewed {
		res.Body.Close()
		c.renewed = true
		if err := c.session.Renew(ctx); err != nil {
			return AuthFailure(err, c.Context.Host)
		}
		c.token = c.session.Token()
		return c.request(ctx, method, path, query, key, body, target)
	}
	if res.StatusCode != http.StatusOK && !(method == http.MethodPost && res.StatusCode == http.StatusCreated) {
		failure := responseError(res)
		if failure.Code == "stale_dataset" {
			c.invalidate()
		}
		return failure
	}
	// A connection lost mid-body is a network failure, which may be retried.
	data, err := io.ReadAll(res.Body)
	if err != nil {
		return Failure(8, "network", "Lost the connection to Codaset.")
	}
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.UseNumber()
	if err := dec.Decode(target); err != nil {
		return invalidResponse()
	}
	return nil
}

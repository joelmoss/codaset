// Package api shares Codaset v1 requests and dataset boundaries between CLI and MCP.
package api

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/url"
	"os"
	"strings"
	"time"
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
}

var transport = &http.Client{
	Timeout:       30 * time.Second,
	CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
}

// Open a client for one command or tool invocation. All subsequent reads must agree
// with this context, including name lookups and later pages.
func Open(ctx context.Context, label string) (*Client, error) {
	host := strings.TrimRight(os.Getenv("CODASET_HOST"), "/")
	if host == "" {
		host = "https://codaset.app"
	}
	u, err := url.Parse(host)
	if err != nil || u.Hostname() == "" || u.User != nil || u.Path != "" ||
		u.RawQuery != "" || u.Fragment != "" || (u.Scheme != "https" && !(u.Scheme == "http" && loopback(u.Hostname()))) {
		return nil, Invalid("Set CODASET_HOST to a Codaset HTTPS origin. Plain HTTP is only for localhost.")
	}
	c := &Client{token: os.Getenv("CODASET_TOKEN"), label: label}
	if strings.TrimSpace(c.token) == "" {
		return nil, Failure(3, "missing_token", "CODASET_TOKEN is missing.")
	}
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
	if key != "" {
		// A lost response needs an explicit retry, even with an idempotency key.
		req.GetBody = nil
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Idempotency-Key", key)
	}
	res, err := transport.Do(req)
	if err != nil {
		return Failure(8, "network", "Could not reach Codaset.")
	}
	defer res.Body.Close()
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

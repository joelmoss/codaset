package auth

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	_ "embed"
	"errors"
	"fmt"
	"html/template"
	"io"
	"net"
	"net/http"
	"os/exec"
	"runtime"
	"strings"
	"sync"
	"time"

	"golang.org/x/oauth2"
)

// LoginTimeout bounds the wait for the browser to return to the CLI.
var LoginTimeout = 5 * time.Minute

// callbackGrace bounds how long the callback page may take to reach the browser before the
// listener closes.
const callbackGrace = 5 * time.Second

type callback struct{ code, err string }

// Login signs in through the browser with an authorization code and PKCE (RFC 8252), then stores
// the credential for host. open receives the authorization URL; notify shows it to the person in
// case the browser does not open.
func Login(ctx context.Context, host string, open func(string) error, notify io.Writer) error {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return fmt.Errorf("%w: %v", ErrNetwork, err)
	}
	defer listener.Close()
	state := rand.Text()
	verifier := oauth2.GenerateVerifier()
	conf := &oauth2.Config{
		ClientID:    ClientID,
		RedirectURL: "http://" + listener.Addr().String() + "/callback",
		Scopes:      strings.Fields(scope),
		Endpoint: oauth2.Endpoint{
			AuthURL: host + "/oauth/authorize", TokenURL: host + "/oauth/token", AuthStyle: oauth2.AuthStyleInParams,
		},
	}
	resource := oauth2.SetAuthURLParam("resource", Resource(host))
	authURL := conf.AuthCodeURL(state, oauth2.S256ChallengeOption(verifier), resource)

	results := make(chan callback, 1)
	server := &http.Server{
		Handler:           callbackHandler(state, results),
		ReadHeaderTimeout: 10 * time.Second,
		WriteTimeout:      callbackGrace,
		IdleTimeout:       callbackGrace,
	}
	go server.Serve(listener)
	// Let the callback page, approval or refusal, finish sending before the listener closes,
	// without waiting longer than callbackGrace on a stalled browser.
	stop := sync.OnceFunc(func() {
		grace, cancel := context.WithTimeout(context.Background(), callbackGrace)
		defer cancel()
		if server.Shutdown(grace) != nil {
			server.Close()
		}
	})
	defer stop()

	fmt.Fprintf(notify, "Opening your browser to sign in to %s.\nIf it does not open, visit:\n%s\n", host, authURL)
	// The printed URL still works when no browser opens.
	_ = open(authURL)

	wait, cancel := context.WithTimeout(ctx, LoginTimeout)
	defer cancel()
	var cb callback
	select {
	case cb = <-results:
		stop()
	case <-wait.Done():
		if ctx.Err() != nil {
			return ctx.Err()
		}
		return ErrTimeout
	}
	if cb.err != "" {
		return fmt.Errorf("%w: %s", ErrDenied, cb.err)
	}
	tok, err := conf.Exchange(context.WithValue(ctx, oauth2.HTTPClient, HTTP), cb.code, oauth2.VerifierOption(verifier), resource)
	if err != nil {
		var refused *oauth2.RetrieveError
		switch {
		case ctx.Err() != nil:
			return ctx.Err()
		case errors.As(err, &refused) && refused.Response.StatusCode < 500:
			return fmt.Errorf("%w: %s", ErrDenied, oauthCode(refused.ErrorCode))
		case errors.As(err, &refused):
			return fmt.Errorf("%w: %s", ErrNetwork, refused.Response.Status)
		default:
			return fmt.Errorf("%w: %v", ErrNetwork, err)
		}
	}
	if !strings.EqualFold(tok.Type(), "bearer") {
		return fmt.Errorf("%w: token type %q", ErrUnexpected, tok.Type())
	}

	unlock, err := lock(ctx, host)
	if err != nil {
		return err
	}
	defer unlock()
	old, oldErr := load(host)
	// A new identifier tells sessions opened with the earlier sign-in that it was replaced.
	next := credential{Login: rand.Text(), AccessToken: tok.AccessToken, RefreshToken: tok.RefreshToken, Expiry: tok.Expiry}
	if err := save(host, next); err != nil {
		return err
	}
	// A repeated login replaces the earlier grant, so end it rather than leave it live.
	if oldErr == nil {
		_ = revoke(ctx, host, old)
	}
	return nil
}

//go:embed callback.html
var callbackHTML string

type callbackPage struct {
	Title, Message  string
	Approved, Retry bool
}

func callbackHandler(state string, results chan<- callback) http.Handler {
	page := template.Must(template.New("callback").Parse(callbackHTML))
	var once sync.Once
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/callback" || r.Method != http.MethodGet {
			http.NotFound(w, r)
			return
		}
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("Referrer-Policy", "no-referrer")
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Header().Set("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'")
		w.Header().Set("Connection", "close")
		q := r.URL.Query()
		// Anything else on this machine can reach the listener; only the browser knows the state.
		if subtle.ConstantTimeCompare([]byte(q.Get("state")), []byte(state)) != 1 {
			w.WriteHeader(http.StatusBadRequest)
			page.Execute(w, callbackPage{
				Title:   "This sign-in link doesn’t match",
				Message: "Open the latest Codaset sign-in link from your terminal instead.",
			})
			return
		}
		cb := callback{code: q.Get("code")}
		if e := q.Get("error"); e != "" || cb.code == "" {
			cb = callback{err: oauthCode(e)}
		}
		// The terminal confirms sign-in only after the credential has been saved.
		switch cb.err {
		case "":
			page.Execute(w, callbackPage{
				Title:    "Codaset CLI access approved",
				Message:  "You can close this tab and return to your terminal.",
				Approved: true,
			})
		case "access_denied":
			page.Execute(w, callbackPage{
				Title:   "Access denied",
				Message: "You didn’t give the Codaset CLI access to your account. You can close this tab.",
			})
		default:
			page.Execute(w, callbackPage{
				Title:   "Sign-in failed",
				Message: "To try again, run this command in your terminal:",
				Retry:   true,
			})
		}
		if f, ok := w.(http.Flusher); ok {
			f.Flush()
		}
		once.Do(func() { results <- cb })
	})
}

// oauthCode keeps an error code from the server or browser printable.
func oauthCode(code string) string {
	code = strings.Map(func(r rune) rune {
		if r == '_' || r >= 'a' && r <= 'z' {
			return r
		}
		return -1
	}, code)
	if code == "" || len(code) > 40 {
		return "invalid_request"
	}
	return code
}

// OpenBrowser opens url in the default browser without a shell.
func OpenBrowser(url string) error {
	name := "xdg-open"
	if runtime.GOOS == "darwin" {
		name = "open"
	}
	cmd := exec.Command(name, url)
	if err := cmd.Start(); err != nil {
		return err
	}
	go cmd.Wait()
	return nil
}

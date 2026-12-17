package main_test

import (
	"bytes"
	"context"
	"fmt"
	"io"
	"io/fs"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"testing"
	"time"
)

const added = `{"dataset_id":"` + dataset + `","data":` + comment + `,"dry_run":false,"warnings":[],"effects":[],"undo_token":null}`

// start runs the binary in the background, for tests that interrupt it.
func (s terminal) start(stdin io.Reader, args ...string) (*exec.Cmd, *bytes.Buffer, *bytes.Buffer) {
	s.t.Helper()
	ctx, cancel := context.WithTimeout(s.t.Context(), 5*time.Second)
	s.t.Cleanup(cancel)
	cmd := exec.CommandContext(ctx, binary, args...)
	cmd.Dir = s.dir
	cmd.Stdin = stdin
	cmd.Env = []string{"HOME=" + s.dir, "PATH=" + os.Getenv("PATH"), "CODASET_HOST=" + s.host,
		"CODASET_TOKEN=synthetic", "NO_COLOR=1", "CODASET_SESSION=first"}
	var out, diag bytes.Buffer
	cmd.Stdout, cmd.Stderr = &out, &diag
	if err := cmd.Start(); err != nil {
		s.t.Fatal(err)
	}
	return cmd, &out, &diag
}

// journal lists the saved pending requests of the test's user cache.
func (s terminal) journal() []string {
	s.t.Helper()
	var paths []string
	filepath.WalkDir(s.dir, func(path string, d fs.DirEntry, err error) error {
		if err == nil && !d.IsDir() && filepath.Base(filepath.Dir(path)) == "pending" &&
			!strings.HasPrefix(d.Name(), ".") && !strings.HasSuffix(d.Name(), ".lock") {
			paths = append(paths, path)
		}
		return nil
	})
	return paths
}

func TestReplayKeepsJournalUnlessSettled(t *testing.T) {
	refusals := []struct {
		status      int
		body        string
		exit        int
		settled     bool
		description string
	}{
		{401, `{"error":{"code":"invalid_credentials","message":"Revoked.","retryable":false}}`, 3, false, "revoked token"},
		{403, `{"error":{"code":"insufficient_scope","message":"Requires comments:write.","retryable":false}}`, 5, false, "scope"},
		{404, `{"error":{"code":"not_found","message":"Resource not found.","retryable":false}}`, 4, false, "visibility"},
		{400, `<html>Bad request</html>`, 1, false, "proxy"},
		{422, `{"error":{"code":"invalid_request","message":"Expected an addComment JSON body.","retryable":false}}`, 6, false, "schema check before the receipt"},
		{422, `{"error":{"code":"invalid","message":"Body is too long.","retryable":false}}`, 6, true, "refused by the command"},
	}
	for _, refusal := range refusals {
		t.Run(refusal.description, func(t *testing.T) {
			var calls atomic.Int32
			keys := make(chan string, 4)
			s := setup(t, map[string]http.HandlerFunc{
				"POST " + discussion: func(w http.ResponseWriter, r *http.Request) {
					keys <- r.Header.Get("Idempotency-Key")
					switch calls.Add(1) {
					case 1:
						panic(http.ErrAbortHandler)
					case 2:
						w.WriteHeader(refusal.status)
						fmt.Fprint(w, refusal.body)
						return
					}
					w.WriteHeader(201)
					fmt.Fprint(w, added)
				},
			})
			s.run(0, "status")
			args := []string{"card", "comment", card, "--body", "Use A4\n"}
			s.run(8, args...)
			s.run(refusal.exit, args...)
			s.run(0, args...)
			first, replay, last := <-keys, <-keys, <-keys
			if replay != first || (last == first) == refusal.settled {
				t.Fatalf("keys %q %q %q", first, replay, last)
			}
		})
	}
}

func TestReplaysAreMarkedAndCanBeDiscarded(t *testing.T) {
	var calls atomic.Int32
	keys := make(chan string, 6)
	s := setup(t, map[string]http.HandlerFunc{
		"POST " + discussion: func(w http.ResponseWriter, r *http.Request) {
			keys <- r.Header.Get("Idempotency-Key")
			if calls.Add(1)%2 == 1 {
				panic(http.ErrAbortHandler)
			}
			w.WriteHeader(201)
			fmt.Fprint(w, added)
		},
	})
	s.run(0, "status")
	args := []string{"card", "comment", card, "--body", "Use A4\n"}
	s.run(8, args...)
	first := <-keys
	list := s.run(0, "pending", "list")
	if !strings.Contains(list, first) || !strings.Contains(list, "addComment") || !strings.Contains(list, card) {
		t.Fatal(list)
	}
	if got := s.run(0, args...); !strings.Contains(got, "replayed") || <-keys != first {
		t.Fatal(got)
	}
	if got := s.run(0, "pending", "list", "--json"); !strings.Contains(got, `"data":[]`) {
		t.Fatal(got)
	}

	s.run(8, append(args, "--json")...)
	second := <-keys
	s.run(4, "pending", "discard", "unknown-key")
	s.run(0, "pending", "discard", second)
	if got := s.run(0, append(args, "--json")...); strings.Contains(got, "replayed") || <-keys == second {
		t.Fatal("discarded request was replayed: " + got)
	}

	s.run(8, append(args, "--json")...)
	third := <-keys
	if got := s.run(0, append(args, "--json")...); !strings.Contains(got, `"replayed":true`) || <-keys != third {
		t.Fatal(got)
	}
}

// Discard reads the entry's key before it takes the lock. If the named write is confirmed and a
// new identical write saves its own journal at the same path in between, discard must keep it.
func TestDiscardKeepsAReplacementJournal(t *testing.T) {
	keys := make(chan string, 1)
	s := setup(t, map[string]http.HandlerFunc{
		"POST " + discussion: func(w http.ResponseWriter, r *http.Request) {
			keys <- r.Header.Get("Idempotency-Key")
			panic(http.ErrAbortHandler)
		},
	})
	s.run(0, "status")
	s.run(8, "card", "comment", card, "--body", "Use A4\n")
	first := <-keys
	paths := s.journal()
	if len(paths) != 1 {
		t.Fatal(paths)
	}
	entry := paths[0]
	original, err := os.ReadFile(entry)
	if err != nil {
		t.Fatal(err)
	}
	replacement := bytes.Replace(original, []byte(first), []byte("REPLACEMENT"), 1)
	// A FIFO holds discard in its unlocked read until the replacement is in place.
	if os.Remove(entry) != nil || syscall.Mkfifo(entry, 0o600) != nil {
		t.Fatal("cannot make the FIFO")
	}
	discard, out, diag := s.start(nil, "pending", "discard", first, "--json")
	fifo, err := os.OpenFile(entry, os.O_WRONLY, 0)
	if err != nil {
		t.Fatal(err)
	}
	fifo.Write(original)
	staged := filepath.Join(filepath.Dir(entry), ".replacement")
	if os.WriteFile(staged, replacement, 0o600) != nil || os.Rename(staged, entry) != nil {
		t.Fatal("cannot save the replacement journal")
	}
	fifo.Close()
	err = discard.Wait()
	if kept, _ := os.ReadFile(entry); !bytes.Equal(kept, replacement) {
		t.Fatalf("discarded the replacement journal: %v %s %s", err, out, diag)
	}
	if err == nil || !strings.Contains(out.String(), "pending_changed") {
		t.Fatalf("expected a pending_changed refusal: %v %s %s", err, out, diag)
	}
}

func TestOldPendingRequestIsNotReplayedSilently(t *testing.T) {
	var calls atomic.Int32
	keys := make(chan string, 3)
	s := setup(t, map[string]http.HandlerFunc{
		"POST " + discussion: func(w http.ResponseWriter, r *http.Request) {
			keys <- r.Header.Get("Idempotency-Key")
			if calls.Add(1) == 1 {
				panic(http.ErrAbortHandler)
			}
			w.WriteHeader(201)
			fmt.Fprint(w, added)
		},
	})
	s.run(0, "status")
	args := []string{"card", "comment", card, "--body", "Use A4\n"}
	s.run(8, args...)
	first := <-keys
	old := time.Now().Add(-48 * time.Hour)
	for _, path := range s.journal() {
		os.Chtimes(path, old, old)
	}
	got := s.run(7, append(args, "--json")...)
	for _, want := range []string{"pending_operation", first, "codaset pending discard"} {
		if !strings.Contains(got, want) {
			t.Fatalf("missing %q: %s", want, got)
		}
	}
	s.run(0, append(args, "--idempotency-key", first)...)
	if <-keys != first {
		t.Error("explicit key must still replay an old request")
	}
}

func TestCorruptPendingRequestExplainsDiscard(t *testing.T) {
	s := setup(t, map[string]http.HandlerFunc{
		"POST " + discussion: func(w http.ResponseWriter, r *http.Request) { panic(http.ErrAbortHandler) },
	})
	s.run(0, "status")
	args := []string{"card", "comment", card, "--body", "Use A4\n"}
	s.run(8, args...)
	paths := s.journal()
	if len(paths) != 1 || os.WriteFile(paths[0], []byte("{"), 0o600) != nil {
		t.Fatal(paths)
	}
	got := s.run(1, append(args, "--json")...)
	if !strings.Contains(got, "pending_corrupt") || !strings.Contains(got, "codaset pending discard "+filepath.Base(paths[0])[:12]) {
		t.Fatal(got)
	}
	if list := s.run(0, "pending", "list"); !strings.Contains(list, "unreadable") {
		t.Fatal(list)
	}
	s.run(0, "pending", "discard", filepath.Base(paths[0])[:12])
	if len(s.journal()) != 0 {
		t.Fatal("corrupt request kept")
	}
}

func TestRetryableWriteResponsesKeepTheKey(t *testing.T) {
	for _, status := range []int{429, 503} {
		var calls atomic.Int32
		keys := make(chan string, 2)
		s := setup(t, map[string]http.HandlerFunc{
			"POST " + discussion: func(w http.ResponseWriter, r *http.Request) {
				keys <- r.Header.Get("Idempotency-Key")
				if calls.Add(1) == 1 {
					w.WriteHeader(status)
					fmt.Fprint(w, `{"error":{"code":"busy","message":"Try later.","retryable":true}}`)
					return
				}
				w.WriteHeader(201)
				fmt.Fprint(w, added)
			},
		})
		s.run(0, "status")
		args := []string{"card", "comment", card, "--body", "Use A4\n", "--json"}
		got := s.run(8, args...)
		first := <-keys
		if !strings.Contains(got, `"retryable":true`) || !strings.Contains(got, `"idempotency_key":"`+first+`"`) {
			t.Fatalf("%d: %s", status, got)
		}
		s.run(0, args...)
		if <-keys != first {
			t.Errorf("%d: retry used a new key", status)
		}
	}
}

func TestInterruptKeepsTheKey(t *testing.T) {
	arrived := make(chan string, 1)
	s := setup(t, map[string]http.HandlerFunc{
		"POST " + discussion: func(w http.ResponseWriter, r *http.Request) {
			io.ReadAll(r.Body) // The server notices a closed connection only after the body.
			arrived <- r.Header.Get("Idempotency-Key")
			<-r.Context().Done()
		},
	})
	s.run(0, "status")
	cmd, out, diag := s.start(nil, "card", "comment", card, "--body", "Use A4\n", "--json")
	key := <-arrived
	cmd.Process.Signal(syscall.SIGINT)
	cmd.Wait()
	if cmd.ProcessState.ExitCode() != 130 || !strings.Contains(diag.String(), `"idempotency_key":"`+key+`"`) ||
		!strings.Contains(diag.String(), "interrupted") || out.String() != diag.String() {
		t.Fatalf("%d %s", cmd.ProcessState.ExitCode(), diag)
	}
}

func TestOwnWritesRefreshHistoryAndSavedFields(t *testing.T) {
	var seq atomic.Int64
	seq.Store(1)
	detailBody := func() string {
		return strings.Replace(`{"dataset_id":"`+dataset+`","data":{`+summary+`,"description":null,"history_seq":SEQ,"actions":[]}}`,
			"SEQ", fmt.Sprint(seq.Load()), 1)
	}
	result := func() string {
		return strings.Replace(detailBody(), `"actions":[]}}`, `"actions":[]},"dry_run":false,"warnings":[],"effects":[],"undo_token":null}`, 1)
	}
	var kind atomic.Value
	kind.Store("bug")
	s := setup(t, map[string]http.HandlerFunc{
		cardPath: func(w http.ResponseWriter, r *http.Request) {
			fmt.Fprint(w, strings.Replace(detailBody(), `"type":"bug"`, `"type":"`+kind.Load().(string)+`"`, 1))
		},
		"/api/v1/workflows/" + user: reply(workflow),
		"POST " + cardPath + "/close": func(w http.ResponseWriter, r *http.Request) {
			seq.Add(1)
			fmt.Fprint(w, result())
		},
		"POST " + cardPath + "/reopen": func(w http.ResponseWriter, r *http.Request) {
			seq.Add(1)
			fmt.Fprint(w, result())
		},
		"PATCH " + cardPath: func(w http.ResponseWriter, r *http.Request) {
			body, _ := io.ReadAll(r.Body)
			next := "feature"
			if kind.Load() == "feature" {
				next = "chore"
			}
			if !strings.Contains(string(body), `"originals":{"type":"`+kind.Load().(string)+`"}`) {
				t.Errorf("unexpected edit %s", body)
			}
			kind.Store(next)
			// Like the server, an edit neither checks nor advances the history sequence.
			fmt.Fprint(w, strings.Replace(result(), `"type":"bug"`, `"type":"`+next+`"`, 1))
		},
	})
	s.run(0, "card", "view", card)
	s.run(0, "card", "close", card, "--outcome", "Success")
	s.run(0, "card", "reopen", card)
	s.run(0, "card", "edit", card, "--type", "feature")
	s.run(0, "card", "edit", card, "--type", "chore")
}

// Edits and assignments don't check history, so their response can carry someone else's later
// close. Remembering it would let the next history-checked write pass against an unseen state.
func TestEditAndAssignNeverObserveHistory(t *testing.T) {
	for _, change := range [][]string{{"edit", card, "--type", "feature"}, {"assign", card, "me"}, {"edit", card, "--title", "Mine", "--json"}, {"assign", card, "me", "--json"}} {
		t.Run(strings.Join(change, " "), func(t *testing.T) {
			var seq atomic.Int64
			seq.Store(5)
			body := func() string {
				return strings.Replace(`{"dataset_id":"`+dataset+`","data":{`+summary+`,"description":null,"history_seq":SEQ,"actions":[]}}`,
					"SEQ", fmt.Sprint(seq.Load()), 1)
			}
			result := func(w http.ResponseWriter, r *http.Request) {
				fmt.Fprint(w, strings.Replace(body(), `"actions":[]}}`, `"actions":[]},"dry_run":false,"warnings":[],"effects":[],"undo_token":null}`, 1))
			}
			s := setup(t, map[string]http.HandlerFunc{
				cardPath:                       func(w http.ResponseWriter, r *http.Request) { fmt.Fprint(w, body()) },
				"PATCH " + cardPath:            result,
				"POST " + cardPath + "/assign": result,
				"POST " + cardPath + "/reopen": func(w http.ResponseWriter, r *http.Request) {
					t.Error("reopen sent against an unseen close")
					result(w, r)
				},
			})
			s.run(0, "card", "view", card)
			seq.Store(6) // Another user closes the card.
			s.run(0, append([]string{"card"}, change...)...)
			if got := s.run(7, "card", "reopen", card, "--json"); !strings.Contains(got, "stale_history") {
				t.Fatal(got)
			}
		})
	}
}

func TestUnrelatedWritesRunInParallel(t *testing.T) {
	arrived := make(chan string, 2)
	release := make(chan struct{})
	s := setup(t, map[string]http.HandlerFunc{
		"POST " + discussion: func(w http.ResponseWriter, r *http.Request) {
			body, _ := io.ReadAll(r.Body)
			arrived <- string(body)
			if strings.Contains(string(body), "slow") {
				<-release
			}
			w.WriteHeader(201)
			fmt.Fprint(w, added)
		},
	})
	var once sync.Once
	t.Cleanup(func() { once.Do(func() { close(release) }) })
	s.run(0, "status")
	slow, _, _ := s.start(nil, "card", "comment", card, "--body", "slow")
	<-arrived
	s.run(0, "card", "comment", card, "--body", "quick")
	if got := s.run(7, "card", "comment", card, "--body", "slow", "--json"); !strings.Contains(got, "write_in_progress") {
		t.Error(got)
	}
	once.Do(func() { close(release) })
	if err := slow.Wait(); err != nil {
		t.Error(err)
	}
}

// Observations and pending writes saved before /context sent the email stay usable after it does.
func TestEmailKeyKeepsEarlierPendingWrite(t *testing.T) {
	var withEmail atomic.Bool
	var calls atomic.Int32
	keys := make(chan string, 2)
	s := setup(t, map[string]http.HandlerFunc{
		"/api/v1/context": func(w http.ResponseWriter, r *http.Request) {
			body := identity
			if withEmail.Load() {
				body = strings.Replace(body, `"name":"Ada"`, `"name":"ada@example.test","email":"ada@example.test"`, 1)
			}
			fmt.Fprint(w, body)
		},
		"POST " + discussion: func(w http.ResponseWriter, r *http.Request) {
			keys <- r.Header.Get("Idempotency-Key")
			if calls.Add(1) == 1 {
				panic(http.ErrAbortHandler)
			}
			w.WriteHeader(201)
			fmt.Fprint(w, added)
		},
	})
	s.run(0, "status")
	args := []string{"card", "comment", card, "--body", "Use A4\n"}
	s.run(8, args...)
	withEmail.Store(true)
	if got := s.run(0, args...); !strings.Contains(got, "replayed") {
		t.Fatal(got)
	}
	if first, retry := <-keys, <-keys; first != retry {
		t.Fatalf("new key after the email arrived: %q then %q", first, retry)
	}
}

// A write in flight under the ID key holds its entry's lock. Moving the cache to the email key
// must leave that entry, so the write retires its own journal when it succeeds and the next
// identical command is a new request rather than a replay of the confirmed one.
func TestEmailKeyLeavesAnInFlightJournal(t *testing.T) {
	var withEmail atomic.Bool
	var calls atomic.Int32
	arrived := make(chan string, 2)
	release := make(chan struct{})
	s := setup(t, map[string]http.HandlerFunc{
		"/api/v1/context": func(w http.ResponseWriter, r *http.Request) {
			body := identity
			if withEmail.Load() {
				body = strings.Replace(body, `"name":"Ada"`, `"name":"ada@example.test","email":"ada@example.test"`, 1)
			}
			fmt.Fprint(w, body)
		},
		"POST " + discussion: func(w http.ResponseWriter, r *http.Request) {
			arrived <- r.Header.Get("Idempotency-Key")
			if calls.Add(1) == 1 {
				<-release
			}
			w.WriteHeader(201)
			fmt.Fprint(w, added)
		},
	})
	var once sync.Once
	t.Cleanup(func() { once.Do(func() { close(release) }) })
	s.run(0, "status")
	args := []string{"card", "comment", card, "--body", "Use A4\n"}
	slow, _, diag := s.start(nil, args...)
	first := <-arrived
	withEmail.Store(true)
	s.run(0, "status") // Another process receives the email while the write is in flight.
	once.Do(func() { close(release) })
	if err := slow.Wait(); err != nil {
		t.Fatal(err, diag)
	}
	if paths := s.journal(); len(paths) != 0 {
		t.Fatalf("confirmed write left pending: %v", paths)
	}
	if got := s.run(0, args...); strings.Contains(got, "replayed") {
		t.Fatal(got)
	}
	if again := <-arrived; again == first {
		t.Fatalf("replayed the confirmed request %q", first)
	}
}

// An identical write started under the email key while one is in flight under the ID key must
// wait for it, not send a second request with a new key.
func TestEmailKeyRefusesAnIdenticalWriteInFlightUnderTheIDKey(t *testing.T) {
	var withEmail atomic.Bool
	var calls atomic.Int32
	release := make(chan struct{})
	arrived := make(chan struct{}, 2)
	s := setup(t, map[string]http.HandlerFunc{
		"/api/v1/context": func(w http.ResponseWriter, r *http.Request) {
			body := identity
			if withEmail.Load() {
				body = strings.Replace(body, `"name":"Ada"`, `"name":"ada@example.test","email":"ada@example.test"`, 1)
			}
			fmt.Fprint(w, body)
		},
		"POST " + discussion: func(w http.ResponseWriter, r *http.Request) {
			arrived <- struct{}{}
			if calls.Add(1) == 1 {
				<-release
			}
			w.WriteHeader(201)
			fmt.Fprint(w, added)
		},
	})
	var once sync.Once
	t.Cleanup(func() { once.Do(func() { close(release) }) })
	s.run(0, "status")
	args := []string{"card", "comment", card, "--body", "Use A4\n"}
	slow, _, diag := s.start(nil, args...)
	<-arrived
	withEmail.Store(true)
	got := s.run(7, append(args, "--json")...)
	once.Do(func() { close(release) })
	if err := slow.Wait(); err != nil {
		t.Fatal(err, diag)
	}
	if !strings.Contains(got, "write_in_progress") || calls.Load() != 1 {
		t.Fatalf("%d requests: %s", calls.Load(), got)
	}
	if paths := s.journal(); len(paths) != 0 {
		t.Fatalf("confirmed write left pending: %v", paths)
	}
}

// A process that read /context before the email arrived can recreate the ID-keyed cache after
// another process moved it, and save its journal there. A later run must still replay it.
func TestStrayJournalUnderTheIDKeyIsReplayed(t *testing.T) {
	var withEmail atomic.Bool
	var calls atomic.Int32
	keys := make(chan string, 2)
	s := setup(t, map[string]http.HandlerFunc{
		"/api/v1/context": func(w http.ResponseWriter, r *http.Request) {
			body := identity
			if withEmail.Load() {
				body = strings.Replace(body, `"name":"Ada"`, `"name":"ada@example.test","email":"ada@example.test"`, 1)
			}
			fmt.Fprint(w, body)
		},
		"POST " + discussion: func(w http.ResponseWriter, r *http.Request) {
			keys <- r.Header.Get("Idempotency-Key")
			if calls.Add(1) == 1 {
				panic(http.ErrAbortHandler)
			}
			w.WriteHeader(201)
			fmt.Fprint(w, added)
		},
	})
	s.run(0, "status")
	args := []string{"card", "comment", card, "--body", "Use A4\n"}
	s.run(8, args...)
	first := <-keys
	paths := s.journal()
	if len(paths) != 1 {
		t.Fatal(paths)
	}
	stray, err := os.ReadFile(paths[0])
	if err != nil {
		t.Fatal(err)
	}
	s.run(0, "pending", "discard", first)
	withEmail.Store(true)
	s.run(0, "status") // Moves the ID-keyed observation and cache to the email key.
	legacy := strings.TrimSuffix(filepath.Dir(filepath.Dir(filepath.Dir(paths[0]))), ".cache")
	if _, err := os.Stat(legacy); !os.IsNotExist(err) || len(s.journal()) != 0 {
		t.Fatal("expected the ID-keyed observation to have moved")
	}
	// The racing process recreates the old directory and saves its journal there.
	if os.MkdirAll(filepath.Dir(paths[0]), 0o700) != nil || os.WriteFile(paths[0], stray, 0o600) != nil {
		t.Fatal("cannot recreate the stray journal")
	}
	if got := s.run(0, args...); !strings.Contains(got, "replayed") {
		t.Fatal(got)
	}
	if retry := <-keys; retry != first {
		t.Fatalf("stray journal lost: %q then %q", first, retry)
	}
	if _, err := os.Stat(paths[0]); !os.IsNotExist(err) {
		t.Error("stray journal left under the ID key")
	}
}

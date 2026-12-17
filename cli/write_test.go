package main_test

import (
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"reflect"
	"strings"
	"sync/atomic"
	"testing"
)

const cardPath = "/api/v1/cards/" + card

func mutation(t *testing.T, request string, status int, response string) http.HandlerFunc {
	t.Helper()
	return func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Content-Type") != "application/json" || r.Header.Get("Idempotency-Key") == "" {
			t.Error("expected keyed JSON request")
		}
		var want, got any
		dec := json.NewDecoder(strings.NewReader(request))
		dec.UseNumber()
		if err := dec.Decode(&want); err != nil {
			t.Error(err)
		}
		dec = json.NewDecoder(r.Body)
		dec.UseNumber()
		if err := dec.Decode(&got); err != nil || !reflect.DeepEqual(want, got) {
			t.Errorf("want %s, got %v (%v)", request, got, err)
		}
		w.WriteHeader(status)
		fmt.Fprint(w, response)
	}
}

const saved = `{"dataset_id":"` + dataset + `","data":{` + summary + `},"dry_run":false,"warnings":[],"effects":[],"undo_token":null}`

const detail = `{"dataset_id":"` + dataset + `","data":{` + summary + `,"description":null,"history_seq":9007199254740993,"actions":[]}}`

const history = `{"dataset_id":"` + dataset + `","expected_history_seq":9007199254740993`

const workflow = `{"dataset_id":"` + dataset + `","data":{"id":"` + user + `","name":"Issues","organisation_id":"` + org + `",
	"statuses":[{"id":"` + org + `","name":"Later"},{"id":"` + project + `","name":"Ready"}],
	"outcomes":[{"id":"` + project + `","name":"Success","success":true}],"roles":[]}}`

const comment = `{"id":"` + org + `","card_id":"` + card + `","body":"Use A4\n","author":{"id":"` + user + `","name":"Ada"},"editable":true}`
const discussion = cardPath + "/comments"

func TestPostComment(t *testing.T) {
	s := setup(t, map[string]http.HandlerFunc{
		"POST " + discussion: mutation(t, `{"dataset_id":"`+dataset+`","body":"Use A4\n"}`, 201,
			strings.Replace(saved, "{"+summary+"}", comment, 1)),
	})
	s.run(0, "status")
	s.run(2, "card", "comment", card, "--json")
	s.run(2, "card", "comment", card, "--body", "a", "--body-file", "-")
	got := s.input("Use A4\n", 0, "card", "comment", card, "--body-file", "-")
	if !strings.Contains(got, "Use A4") || !strings.Contains(got, org) {
		t.Error(got)
	}
}

func TestRetryIdenticalRequest(t *testing.T) {
	var calls atomic.Int32
	keys := make(chan string, 5)
	s := setup(t, map[string]http.HandlerFunc{
		"POST " + discussion: func(w http.ResponseWriter, r *http.Request) {
			keys <- r.Header.Get("Idempotency-Key")
			if calls.Add(1) == 1 {
				w.WriteHeader(503)
				fmt.Fprint(w, `{"error":{"code":"unavailable","message":"Try later","retryable":true}}`)
				return
			}
			w.WriteHeader(201)
			fmt.Fprint(w, strings.Replace(saved, "{"+summary+"}", comment, 1))
		},
	})
	s.run(0, "status")
	args := []string{"card", "comment", card, "--body", "Use A4\n", "--json"}
	got := s.run(8, args...)
	first := <-keys
	if first == "" || !strings.Contains(got, `"idempotency_key":"`+first+`"`) || calls.Load() != 1 {
		t.Fatal(got)
	}
	s.run(0, "card", "comment", card, "--body", "Different")
	if key := <-keys; key == first {
		t.Error("reused key for different request")
	}
	s.run(0, args...)
	if key := <-keys; key != first {
		t.Error("lost pending retry key")
	}
	s.run(0, append(args, "--idempotency-key", first)...)
	if key := <-keys; key != first {
		t.Error("ignored explicit key")
	}
	s.run(0, args...)
	if key := <-keys; key == first {
		t.Error("reused completed key for new operation")
	}
}

func TestExplicitRetryCompletesPendingOperation(t *testing.T) {
	keys := make(chan string, 3)
	var calls atomic.Int32
	s := setup(t, map[string]http.HandlerFunc{
		"POST " + discussion: func(w http.ResponseWriter, r *http.Request) {
			keys <- r.Header.Get("Idempotency-Key")
			if calls.Add(1) == 1 {
				w.WriteHeader(503)
				return
			}
			w.WriteHeader(201)
			fmt.Fprint(w, strings.Replace(saved, "{"+summary+"}", comment, 1))
		},
	})
	s.run(0, "status")
	args := []string{"card", "comment", card, "--body", "Use A4\n"}
	s.run(8, args...)
	key := <-keys
	s.run(0, append(args, "--idempotency-key", key)...)
	s.run(0, args...)
	if <-keys != key || <-keys == key {
		t.Error("retry key should be retired on success")
	}
}

func TestRetiredKeyDoesNotLoseAnotherPendingComment(t *testing.T) {
	var lost atomic.Bool
	keys := make(chan string, 2)
	s := setup(t, map[string]http.HandlerFunc{
		"POST " + discussion: func(w http.ResponseWriter, r *http.Request) {
			key := r.Header.Get("Idempotency-Key")
			if key == "retired" {
				w.WriteHeader(409)
				fmt.Fprint(w, `{"error":{"code":"stale_dataset","message":"Key used before reset.","retryable":false}}`)
				return
			}
			keys <- key
			if !lost.Swap(true) {
				panic(http.ErrAbortHandler)
			}
			w.WriteHeader(201)
			fmt.Fprint(w, strings.Replace(saved, "{"+summary+"}", comment, 1))
		},
	})
	s.run(0, "status")
	args := []string{"card", "comment", card, "--body", "Use A4\n"}
	s.run(8, args...)
	s.run(7, "card", "comment", card, "--body", "Other", "--idempotency-key", "retired")
	s.run(7, args...)
	s.run(0, "status")
	s.run(0, args...)
	if first, retry := <-keys, <-keys; first == "" || retry != first {
		t.Fatalf("lost comment key after unrelated rejection: %q then %q", first, retry)
	}
}

func TestStaleDatasetInvalidatesObservations(t *testing.T) {
	var calls atomic.Int32
	keys := make(chan string, 3)
	s := setup(t, map[string]http.HandlerFunc{
		discussion: reply(page(comment, `null`)),
		"POST " + discussion: func(w http.ResponseWriter, r *http.Request) {
			keys <- r.Header.Get("Idempotency-Key")
			if calls.Add(1) == 1 {
				w.WriteHeader(409)
				fmt.Fprint(w, `{"error":{"code":"stale_dataset","message":"Key used before reset.","retryable":false}}`)
				return
			}
			w.WriteHeader(201)
			fmt.Fprint(w, strings.Replace(saved, "{"+summary+"}", comment, 1))
		},
	})
	args := []string{"card", "comment", card, "--body", "Use A4\n", "--json"}
	s.run(7, args...)
	s.run(0, "card", "comments", card)
	got := s.run(7, args...)
	if calls.Load() != 1 || !strings.Contains(got, "stale_dataset") || !strings.Contains(got, "new key") || !strings.Contains(got, "Undo") {
		t.Fatal(got)
	}
	s.run(7, args...)
	s.run(0, "status", "--json")
	s.run(0, args...)
	if calls.Load() != 2 || <-keys == <-keys {
		t.Error("expected a new operation after a fresh read")
	}
}

func TestResetStopsBeforeResolvingOldReference(t *testing.T) {
	var reads atomic.Int32
	var resolutions atomic.Int32
	const next = "00000000-0000-4000-8000-000000000010"
	const replacement = "00000000-0000-4000-8000-000000000011"
	s := setup(t, map[string]http.HandlerFunc{
		"/api/v1/context": func(w http.ResponseWriter, r *http.Request) {
			if reads.Add(1) == 1 {
				fmt.Fprint(w, identity)
				return
			}
			fmt.Fprint(w, strings.Replace(identity, dataset, next, 1))
		},
		"/api/v1/cards/resolve": func(w http.ResponseWriter, r *http.Request) {
			resolutions.Add(1)
			fmt.Fprint(w, strings.NewReplacer(card, replacement, dataset, next).Replace(page("{"+summary+"}", `null`)))
		},
		"/api/v1/cards/" + replacement: reply(strings.NewReplacer(card, replacement, dataset, next).Replace(detail)),
		"POST /api/v1/cards/" + replacement + "/comments": mutation(t, `{"dataset_id":"`+next+`","body":"Use A4\n"}`, 201,
			strings.NewReplacer(card, replacement, dataset, next).Replace(strings.Replace(saved, "{"+summary+"}", comment, 1))),
	})
	s.run(0, "status")
	args := []string{"card", "comment", "codaset#42", "--body", "Use A4\n"}
	s.run(7, args...)
	s.run(7, args...)
	if resolutions.Load() != 0 {
		t.Fatal("resolved a stale reference")
	}
	s.run(0, "card", "view", "codaset#42", "--json")
	s.run(0, args...)
}

func TestWritesNeedAnExplicitReadSession(t *testing.T) {
	s := setup(t, nil)
	s.invoke("", "", nil, 0, "status")
	args := []string{"card", "comment", card, "--body", "Hi"}
	if got := s.invoke("", "", nil, 7, args...); !strings.Contains(got, "CODASET_SESSION") {
		t.Fatal(got)
	}
	first := strings.TrimSpace(s.run(0, "session"))
	second := strings.TrimSpace(s.run(0, "session"))
	if first == "" || second == "" || first == second {
		t.Fatal("expected independent session IDs")
	}
	s.invoke(first, "", nil, 0, "status")
	got := s.invoke(second, "", nil, 7, append(args, "--json", "--idempotency-key", "comment-once")...)
	for _, want := range []string{"unobserved_dataset", "codaset auth status", `"idempotency_key":"comment-once"`, "identical"} {
		if !strings.Contains(got, want) || strings.Contains(got, "new key") {
			t.Fatal(got)
		}
	}
}

func TestFailedWriteOutputKeepsPendingRequest(t *testing.T) {
	for _, format := range []string{"text", "json", "pipe"} {
		t.Run(format, func(t *testing.T) {
			keys := make(chan string, 3)
			s := setup(t, map[string]http.HandlerFunc{
				discussion: reply(page(comment, `null`)),
				"POST " + discussion: func(w http.ResponseWriter, r *http.Request) {
					keys <- r.Header.Get("Idempotency-Key")
					mutation(t, `{"dataset_id":"`+dataset+`","body":"Use A4\n"}`, 201,
						strings.Replace(saved, "{"+summary+"}", comment, 1))(w, r)
				},
			})
			s.run(0, "status")
			args := []string{"card", "comment", card, "--body", "Use A4\n"}
			if format == "json" {
				args = append(args, "--json")
			}
			var diag string
			if format == "pipe" {
				r, w, err := os.Pipe()
				if err != nil {
					t.Fatal(err)
				}
				r.Close()
				defer w.Close()
				s.invoke("first", "", w, -1, args...)
			} else {
				f, err := os.Open(os.DevNull)
				if err != nil {
					t.Fatal(err)
				}
				defer f.Close()
				diag = s.invoke("first", "", f, 1, args...)
			}
			s.run(0, args...)
			s.run(0, args...)
			first, retry, next := <-keys, <-keys, <-keys
			if first != retry || retry == next {
				t.Fatalf("keys after failed output, retry and new comment: %q %q %q", first, retry, next)
			}
			if format != "pipe" && (!strings.Contains(diag, first) || !strings.Contains(diag, "identical")) {
				t.Fatal(diag)
			}
		})
	}
}

func TestFailedOutputNeverRefreshesObservations(t *testing.T) {
	for _, format := range []string{"--json", "--json=false"} {
		s := setup(t, map[string]http.HandlerFunc{
			cardPath:        reply(detail),
			discussion:      reply(page(comment, `null`)),
			"/api/v1/cards": reply(page("{"+summary+"}", `null`)),
		})
		readOnly, err := os.Open(os.DevNull)
		if err != nil {
			t.Fatal(err)
		}
		defer readOnly.Close()
		fail := func(args ...string) {
			t.Helper()
			s.invoke("first", "", readOnly, 1, append(args, format)...)
		}
		fail("status")
		s.run(0, "status", "--quiet")
		s.run(7, "card", "comment", card, "--body", "Hi")
		s.run(0, "status")
		fail("card", "list")
		fail("card", "actions", card)
		fail("card", "comments", card)
		fail("card", "view", card, "--comments")
	}
}

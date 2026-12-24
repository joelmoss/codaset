package main_test

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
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

func TestRelocateToWorkflow(t *testing.T) {
	routes := directory()
	routes[cardPath] = reply(detail)
	routes["/api/v1/workflows/"+user] = reply(workflow)
	routes["POST "+cardPath+"/relocate"] = mutation(t, history+`,"project_id":null,"status_id":"`+org+`"}`, 200, saved)
	s := setup(t, routes)
	s.run(0, "card", "view", card)
	got := s.run(2, "card", "relocate", card, "--workflow", user, "--json")
	if !strings.Contains(got, "ambiguous") || !strings.Contains(got, "--to") {
		t.Error(got)
	}
	s.run(0, "card", "relocate", card, "--workflow", user, "--no-project", "--to", "Later")
}

func TestCloseWithCommentAndUndo(t *testing.T) {
	reversible := strings.Replace(saved, `"undo_token":null`, `"undo_token":"specific"`, 1)
	reversible = strings.Replace(reversible, `"effects":[]`, `"effects":[{"code":"closed_on_arrival","message":"Closed automatically"}]`, 1)
	reversible = strings.Replace(reversible, `"warnings":[]`, `"warnings":[{"code":"limit","message":"Over limit"}]`, 1)
	s := setup(t, map[string]http.HandlerFunc{
		cardPath:                       reply(detail),
		"/api/v1/workflows/" + user:    reply(workflow),
		"POST " + cardPath + "/close":  mutation(t, history+`,"outcome_id":"`+project+`","comment":"All done"}`, 200, reversible),
		"POST " + cardPath + "/reopen": mutation(t, history+`}`, 200, saved),
		"POST " + cardPath + "/undo":   mutation(t, `{"dataset_id":"`+dataset+`","undo_token":"specific"}`, 200, saved),
	})
	s.run(0, "card", "view", card)
	got := s.run(0, "card", "close", card, "--outcome", "Success", "--comment", "All done")
	for _, want := range []string{"Codaset", "specific", "Over limit", "Closed automatically"} {
		if !strings.Contains(got, want) {
			t.Error(got)
		}
	}
	s.run(2, "card", "undo", card)
	s.run(0, "card", "reopen", card)
	if got := s.run(0, "card", "undo", card, "--token", "specific", "--quiet"); got != "" {
		t.Error(got)
	}
}

func TestPreviewAtomicClose(t *testing.T) {
	s := setup(t, map[string]http.HandlerFunc{
		cardPath:                    reply(detail),
		"/api/v1/workflows/" + user: reply(workflow),
		"POST " + cardPath + "/close": mutation(t, history+`,"outcome_id":"`+project+`","comment":"Printed","dry_run":true}`, 200,
			strings.NewReplacer(`"dry_run":false`, `"dry_run":true`, `"closed":false`, `"closed":true,"outcome":"Success"`).Replace(saved)),
	})
	s.run(0, "card", "view", card)
	got := s.run(0, "card", "close", card, "--outcome", "Success", "--comment", "Printed", "--dry-run")
	if !strings.Contains(got, "nothing saved") || !strings.Contains(got, "Success") || !strings.Contains(got, "Printed") {
		t.Error(got)
	}
}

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

func TestChangeScopedComment(t *testing.T) {
	const original = `{"dataset_id":"` + dataset + `","original_body":"Use A4\n"`
	response := strings.Replace(saved, "{"+summary+"}", comment, 1)
	s := setup(t, map[string]http.HandlerFunc{
		discussion:                        reply(page(comment, `null`)),
		"PATCH " + discussion + "/" + org: mutation(t, original+`,"body":"A3"}`, 200, strings.Replace(response, `Use A4\n`, "A3", 1)),
		"DELETE " + discussion + "/" + org: mutation(t, original+`}`, 403,
			`{"error":{"code":"forbidden","message":"Only the author can delete this.","retryable":false}}`),
	})
	s.run(0, "status")
	s.run(2, "comment", "edit", org, "--body", "A3")
	s.run(7, "comment", "delete", org, "--card", card)
	s.run(0, "card", "comments", card)
	got := s.run(5, "comment", "delete", org, "--card", card, "--json")
	if !strings.Contains(got, `"code":"forbidden"`) {
		t.Error(got)
	}
	s.run(0, "card", "comments", card)
	s.run(0, "comment", "edit", org, "--body", "A3")
	s.run(7, "comment", "delete", org, "--card", card)
}

func TestLostCommentEditWithUppercaseUUIDs(t *testing.T) {
	const parent = "a0000000-0000-4000-8000-00000000000a"
	const id = "b0000000-0000-4000-8000-00000000000b"
	path := "/api/v1/cards/" + parent + "/comments"
	before := strings.NewReplacer(org, id, card, parent).Replace(comment)
	after := strings.Replace(before, `Use A4\n`, "A3", 1)
	for _, retryID := range []string{strings.ToUpper(id), id} {
		var edited atomic.Bool
		requests := make(chan string, 2)
		discuss := func(w http.ResponseWriter, r *http.Request) {
			row := before
			if edited.Load() {
				row = after
			}
			fmt.Fprint(w, page(row, `null`))
		}
		s := setup(t, map[string]http.HandlerFunc{
			path: discuss,
			strings.Replace(path, parent, strings.ToUpper(parent), 1): discuss,
			"PATCH " + path + "/" + id: func(w http.ResponseWriter, r *http.Request) {
				body, _ := io.ReadAll(r.Body)
				requests <- r.Header.Get("Idempotency-Key") + " " + string(body)
				if !edited.Swap(true) {
					panic(http.ErrAbortHandler)
				}
				fmt.Fprint(w, strings.Replace(saved, "{"+summary+"}", after, 1))
			},
		})
		s.run(0, "card", "comments", parent)
		s.run(8, "comment", "edit", strings.ToUpper(id), "--card", strings.ToUpper(parent), "--body", "A3")
		s.run(0, "comment", "edit", retryID, "--card", strings.ToUpper(parent), "--body", "A3")
		if first, retry := <-requests, <-requests; first != retry || !strings.Contains(first, `"original_body":"Use A4\n"`) {
			t.Errorf("unsafe retry: %s then %s", first, retry)
		}
	}
}

func TestLostAdvanceResponse(t *testing.T) {
	for _, explicit := range []bool{false, true} {
		var historyChanged atomic.Bool
		requests := make(chan string, 2)
		s := setup(t, map[string]http.HandlerFunc{
			cardPath: func(w http.ResponseWriter, r *http.Request) {
				body := detail
				if historyChanged.Load() {
					body = strings.Replace(body, "9007199254740993", "9007199254740994", 1)
				}
				fmt.Fprint(w, body)
			},
			"POST " + cardPath + "/move": func(w http.ResponseWriter, r *http.Request) {
				body, _ := io.ReadAll(r.Body)
				requests <- r.Header.Get("Idempotency-Key") + " " + string(body)
				if !historyChanged.Swap(true) {
					panic(http.ErrAbortHandler)
				}
				fmt.Fprint(w, saved)
			},
		})
		s.run(0, "card", "view", card)
		args := []string{"card", "advance", card}
		if explicit {
			args = append(args, "--idempotency-key", "advance-once")
		}
		s.run(8, args...)
		s.run(0, "card", "view", card)
		s.run(0, args...)
		if first, second := <-requests, <-requests; first != second || explicit && !strings.HasPrefix(first, "advance-once ") {
			t.Errorf("unsafe retry: %s then %s", first, second)
		}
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
	s.run(2, "comment", "delete", org)
	s.run(0, args...)
	if calls.Load() != 2 || <-keys == <-keys {
		t.Error("expected a new operation after a fresh read")
	}
}

func TestResetRecreatesOperatorWithoutAnObservedDataset(t *testing.T) {
	const newDataset = "00000000-0000-4000-8000-000000000010"
	const newOperator = "00000000-0000-4000-8000-000000000011"
	var reset atomic.Bool
	s := setup(t, map[string]http.HandlerFunc{
		"/api/v1/context": func(w http.ResponseWriter, r *http.Request) {
			body := identity
			if reset.Load() {
				body = strings.NewReplacer(dataset, newDataset, user, newOperator).Replace(body)
			}
			fmt.Fprint(w, body)
		},
		cardPath: func(w http.ResponseWriter, r *http.Request) {
			if reset.Load() {
				t.Error("looked up the old card before a fresh read")
			}
			fmt.Fprint(w, detail)
		},
	})
	s.run(0, "card", "view", card)
	reset.Store(true)
	got := s.run(7, "card", "edit", card, "--body", "stale", "--dry-run", "--json")
	if !strings.Contains(got, `"code":"unobserved_dataset"`) || !strings.Contains(got, "codaset auth status") ||
		!strings.Contains(got, "dataset ID") || strings.Contains(got, "new key") {
		t.Fatal(got)
	}
	status := s.run(0, "auth", "status")
	if !strings.Contains(status, newDataset) || !strings.Contains(status, newOperator) {
		t.Fatal(status)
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

func TestMoveDestinations(t *testing.T) {
	actions := `[{"verb":"pause","status":"Later","status_id":"` + org + `"},
		{"verb":"pause","status":"Blocked","status_id":"` + project + `"},
		{"verb":"move","status":"Later","status_id":"` + org + `"}]`
	for _, tc := range []struct {
		verb, to, extra string
	}{
		{"advance", "", ""}, {"resume", "", ""},
		{"pause", "Blocked", `,"status_id":"` + project + `"`},
		{"move", "Later", `,"status_id":"` + org + `"`},
	} {
		s := setup(t, map[string]http.HandlerFunc{
			cardPath:                     reply(strings.Replace(detail, "[]", actions, 1)),
			"/api/v1/workflows/" + user:  reply(strings.Replace(workflow, "Ready", "Blocked", 1)),
			"POST " + cardPath + "/move": mutation(t, history+`,"verb":"`+tc.verb+`"`+tc.extra+`}`, 200, saved),
		})
		s.run(0, "card", "view", card)
		args := []string{"card", tc.verb, card}
		if tc.verb == "pause" {
			if got := s.run(2, args...); !strings.Contains(got, "--to") {
				t.Error(got)
			}
		}
		if tc.to != "" {
			args = append(args, "--to", tc.to)
		}
		s.run(0, args...)
	}
}

func TestStagedDestinations(t *testing.T) {
	actions := `[{"verb":"move","status":"Build · Doing","status_id":"` + org + `"},
		{"verb":"move","status":"Ship · Doing","status_id":"` + project + `"},
		{"verb":"pause","status":"Build · Doing","status_id":"` + org + `"}]`
	stages := strings.NewReplacer(`"Later"`, `"Doing","label":"Build · Doing"`,
		`"Ready"`, `"Doing","label":"Ship · Doing"`).Replace(workflow)
	s := setup(t, map[string]http.HandlerFunc{
		cardPath:                    reply(strings.Replace(detail, "[]", actions, 1)),
		"/api/v1/workflows/" + user: reply(stages),
		"POST " + cardPath + "/move": func(w http.ResponseWriter, r *http.Request) {
			var body struct {
				Verb string
				ID   string `json:"status_id"`
			}
			if json.NewDecoder(r.Body).Decode(&body) != nil ||
				!(body.Verb == "pause" && body.ID == org || body.Verb == "move" && body.ID == project) {
				t.Errorf("wrong destination: %+v", body)
			}
			fmt.Fprint(w, saved)
		},
		"POST " + cardPath + "/relocate": mutation(t, history+`,"status_id":"`+org+`"}`, 200, saved),
	})
	s.run(0, "card", "view", card)
	s.run(0, "card", "pause", card, "--to", "doing")
	s.run(2, "card", "move", card, "--to", "Doing")
	s.run(0, "card", "move", card, "--to", "Ship · Doing")
	s.run(0, "card", "move", card, "--to", project)
	s.run(0, "card", "relocate", card, "--workflow", user, "--to", "Build · Doing")
}

func TestWritesNeedAnExplicitReadSession(t *testing.T) {
	s := setup(t, nil)
	s.invoke("", "", nil, 0, "status")
	args := []string{"card", "comment", card, "--body", "Hi"}
	// A missing session is a setup error (#164), not a conflict.
	if got := s.invoke("", "", nil, 2, args...); !strings.Contains(got, "CODASET_SESSION") {
		t.Fatal(got)
	}
	first := strings.TrimSpace(s.run(0, "session"))
	second := strings.TrimSpace(s.run(0, "session"))
	if first == "" || second == "" || first == second {
		t.Fatal("expected independent session IDs")
	}
	s.invoke(first, "", nil, 0, "status")
	got := s.invoke(second, "", nil, 7, append(args, "--json", "--idempotency-key", "comment-once")...)
	for _, want := range []string{"unobserved_dataset", "codaset auth status", `"idempotency_key":"comment-once"`, "identical", "restore", "CODASET_SESSION"} {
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
			s.run(7, "comment", "delete", org, "--card", card)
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
		s.run(7, "card", "edit", card, "--title", "Unseen")
		s.run(7, "card", "advance", card)
		s.run(7, "comment", "delete", org, "--card", card)
	}
}

func TestWritesRequireObservedFieldsAndHistory(t *testing.T) {
	var changed atomic.Bool
	s := setup(t, map[string]http.HandlerFunc{
		cardPath: func(w http.ResponseWriter, r *http.Request) {
			body := detail
			if changed.Load() {
				body = strings.NewReplacer("Test the printer", "New title", `"assignee_id":null`, `"assignee_id":"`+user+`"`, "9007199254740993", "9007199254740994").Replace(body)
			}
			fmt.Fprint(w, body)
		},
		"PATCH " + cardPath: mutation(t, `{"dataset_id":"`+dataset+`","changes":{"description":"Ink"},"originals":{"description":null}}`, 200, saved),
		discussion: func(w http.ResponseWriter, r *http.Request) {
			row := comment
			if changed.Load() {
				row = strings.Replace(row, "A4", "A3", 1)
			}
			fmt.Fprint(w, page(row, `null`))
		},
	})
	s.run(0, "status")
	s.run(7, "card", "edit", card, "--title", "Unseen")
	s.run(0, "card", "view", card, "--comments")
	changed.Store(true)
	s.invoke("second", "", nil, 0, "card", "view", card, "--comments", "--json")
	s.run(7, "comment", "delete", org)
	s.run(7, "card", "edit", card, "--title", "Mine")
	s.run(7, "card", "assign", card, "me")
	s.run(7, "card", "advance", card)
	s.run(0, "card", "edit", card, "--body", "Ink")
}

func TestSummaryAndSavedEditOnlyRefreshVisibleFields(t *testing.T) {
	var edited atomic.Bool
	s := setup(t, map[string]http.HandlerFunc{
		"/api/v1/cards": reply(page("{"+summary+"}", `null`)),
		cardPath: func(w http.ResponseWriter, r *http.Request) {
			body := detail
			if edited.Load() {
				body = strings.Replace(body, "Test the printer", "Colour", 1)
			}
			fmt.Fprint(w, body)
		},
		"PATCH " + cardPath: func(w http.ResponseWriter, r *http.Request) {
			before, after := "Test the printer", "Colour"
			if edited.Swap(true) {
				before, after = "Colour", "Colour printing"
			}
			mutation(t, `{"dataset_id":"`+dataset+`","originals":{"title":"`+before+`"},"changes":{"title":"`+after+`"}}`,
				200, strings.Replace(saved, "Test the printer", after, 1))(w, r)
		},
	})
	s.run(0, "card", "list", "--all-projects")
	s.run(0, "card", "edit", card, "--title", "Colour")
	s.run(7, "card", "edit", card, "--body", "Unseen")
	s.run(0, "card", "edit", card, "--title", "Colour printing")
}

func TestPreviewEdit(t *testing.T) {
	s := setup(t, map[string]http.HandlerFunc{
		"/api/v1/cards/resolve": reply(page("{"+summary+"}", `null`)),
		cardPath:                reply(detail),
		"PATCH " + cardPath: mutation(t, `{"dataset_id":"`+dataset+`","dry_run":true,
			"changes":{"description":"## Ink\n","title":"Colour"},
			"originals":{"description":null,"title":"Test the printer"}}`, 200,
			`{"dataset_id":"`+dataset+`","data":{`+strings.Replace(summary, "Test the printer", "Colour", 1)+`,
			"description":"## Ink\n"},"dry_run":true,"warnings":[],"effects":[],"undo_token":null}`),
	})
	s.run(0, "card", "view", card)
	if err := os.WriteFile(filepath.Join(s.dir, "ink.md"), []byte("## Ink\n"), 0600); err != nil {
		t.Fatal(err)
	}
	got := s.run(0, "card", "edit", "codaset#42", "--title", "Colour", "--body-file", "ink.md", "--dry-run")
	for _, want := range []string{"Codaset", "nothing saved", "Colour", "## Ink"} {
		if !strings.Contains(got, want) {
			t.Errorf("missing %q: %s", want, got)
		}
	}
}

func TestLostCreateUsesOriginalDestinationAfterRename(t *testing.T) {
	routes := directory()
	var renamed atomic.Bool
	routes["/api/v1/projects"] = func(w http.ResponseWriter, r *http.Request) {
		name := "Codaset"
		if renamed.Load() {
			name = "Renamed"
		}
		fmt.Fprint(w, page(`{"id":"`+project+`","name":"`+name+`","organisation_id":"`+org+`"},
			{"id":"`+user+`","name":"Workroom","organisation_id":"`+org+`"}`, `null`))
	}
	requests := make(chan string, 3)
	routes["POST /api/v1/cards"] = func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		requests <- r.Header.Get("Idempotency-Key") + " " + string(body)
		if !renamed.Swap(true) {
			panic(http.ErrAbortHandler)
		}
		w.WriteHeader(201)
		fmt.Fprint(w, saved)
	}
	s := setup(t, routes)
	s.git("init", "-q")
	s.git("remote", "add", "origin", "git@github.com:joelmoss/codaset.git")
	s.run(0, "status")
	args := []string{"card", "create", "--title", "Print", "--type", "bug"}
	s.run(8, args...)
	s.git("remote", "set-url", "origin", "git@github.com:joelmoss/workroom.git")
	s.run(0, args...)
	s.git("remote", "set-url", "origin", "git@github.com:joelmoss/codaset.git")
	s.run(0, args...)
	first, other, retry := <-requests, <-requests, <-requests
	if first != retry || !strings.Contains(first, `"project_id":"`+project+`"`) || !strings.Contains(other, `"project_id":"`+user+`"`) {
		t.Fatalf("unsafe create retry: %s, %s, %s", first, other, retry)
	}
}

func TestCreateFromStdin(t *testing.T) {
	routes := directory()
	routes["POST /api/v1/cards"] = mutation(t, `{"dataset_id":"`+dataset+`","organisation_id":"`+org+`",
		"project_id":"`+project+`","workflow_id":"`+user+`","assignee_id":"`+user+`",
		"title":"Test the printer","type":"bug","description":"# Test\n\nInk\n"}`, 201, saved)
	s := setup(t, routes)
	s.run(0, "status")
	got := s.input("# Test\n\nInk\n", 0, "card", "create", "--title", "Test the printer", "--type", "bug",
		"--project", "Codaset", "--workflow", user, "--assignee", "me", "--body-file", "-", "--json")
	for _, want := range []string{`"environment":"test"`, dataset, `"data":{`, "Codaset", "Test the printer", `"dry_run":false`} {
		if !strings.Contains(got, want) {
			t.Errorf("missing %q: %s", want, got)
		}
	}
}

func TestTextCreateRemembersSuppliedFields(t *testing.T) {
	created := strings.Replace(saved, `"type":"bug"`, `"type":"bug","description":"Ink"`, 1)
	edits := make(chan string, 3)
	routes := directory()
	routes["POST /api/v1/cards"] = func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		w.WriteHeader(201)
		if strings.Contains(string(body), `"description"`) {
			fmt.Fprint(w, created)
		} else {
			fmt.Fprint(w, saved)
		}
	}
	routes[cardPath] = reply(strings.Replace(detail, `"description":null`, `"description":"Ink"`, 1))
	routes["PATCH "+cardPath] = func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		edits <- string(body)
		fmt.Fprint(w, saved)
	}
	s := setup(t, routes)
	s.run(0, "status")
	s.run(0, "card", "create", "--title", "Test the printer", "--type", "bug", "--body", "Ink", "--project", "Codaset")
	s.run(0, "card", "edit", card, "--body", "Toner")
	s.run(0, "card", "edit", card, "--type", "chore")
	for _, want := range []string{`"originals":{"description":"Ink"}`, `"originals":{"type":"bug"}`} {
		if got := <-edits; !strings.Contains(got, want) {
			t.Errorf("want %s in %s", want, got)
		}
	}

	s = setup(t, routes)
	s.run(0, "status")
	s.run(0, "card", "create", "--title", "Test the printer", "--type", "bug", "--project", "Codaset")
	s.run(7, "card", "edit", card, "--body", "Unseen")
}

func TestCreateChild(t *testing.T) {
	routes := directory()
	routes[cardPath] = reply(detail)
	routes["POST "+cardPath+"/children"] = mutation(t, `{"dataset_id":"`+dataset+`","title":"Print",
		"description":"Ink","project_id":"`+project+`","workflow_id":"`+user+`"}`, 201,
		strings.Replace(saved, summary, strings.Replace(summary, card, org, 1)+`,"parent_id":"`+card+`","parent":"Test the printer"`, 1))
	s := setup(t, routes)
	s.run(0, "status")
	s.run(2, "card", "create-child", card, "--title", "Print", "--project", "Codaset", "--no-project")
	got := s.run(0, "card", "create-child", card, "--title", "Print", "--body", "Ink",
		"--project", "Codaset", "--workflow", user)
	if !strings.Contains(got, "Parent: Test the printer ("+card+")") {
		t.Error(got)
	}
}

func TestPreviewedCreateShowsNoNumber(t *testing.T) {
	numbered := strings.Replace(saved, summary, summary+`,"number":"CODA-9"`, 1)
	routes := directory()
	routes["POST /api/v1/cards"] = func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		preview := strings.Contains(string(body), `"dry_run":true`)
		w.WriteHeader(201)
		fmt.Fprint(w, strings.Replace(numbered, `"dry_run":false`, fmt.Sprintf(`"dry_run":%t`, preview), 1))
	}
	s := setup(t, routes)
	s.run(0, "status")
	args := []string{"card", "create", "--title", "Print", "--type", "bug", "--project", "Codaset"}
	if got := s.run(0, append(args, "--dry-run")...); strings.Contains(got, "CODA-9") {
		t.Error(got)
	}
	if got := s.run(0, args...); !strings.Contains(got, "CODA-9") {
		t.Error(got)
	}
}

func TestSetAndRemoveParent(t *testing.T) {
	var parent atomic.Value
	parent.Store("null")
	withParent := func(body string) string {
		return strings.Replace(body, summary, summary+`,"parent":null,"parent_id":`+parent.Load().(string), 1)
	}
	change := func(w http.ResponseWriter, r *http.Request) {
		before, after := parent.Load().(string), `"`+project+`"`
		if before != "null" {
			after = "null"
		}
		parent.Store(after)
		mutation(t, `{"dataset_id":"`+dataset+`","original_parent_id":`+before+`,"parent_id":`+after+`}`, 200,
			strings.Replace(withParent(saved), `"undo_token":null`, `"undo_token":"specific"`, 1))(w, r)
	}
	s := setup(t, map[string]http.HandlerFunc{
		cardPath:                       func(w http.ResponseWriter, r *http.Request) { fmt.Fprint(w, withParent(detail)) },
		"POST " + cardPath + "/parent": change,
	})
	s.run(0, "status")
	s.run(7, "card", "set-parent", card, project)
	s.run(0, "card", "view", card)
	if got := s.run(0, "card", "set-parent", card, project); !strings.Contains(got, "Undo token: specific") {
		t.Error(got)
	}
	if got := s.run(0, "card", "remove-parent", card); !strings.Contains(got, "Parent: none") {
		t.Error(got)
	}
	parent.Store(`"` + org + `"`) // Someone else sets a parent.
	s.run(7, "card", "set-parent", card, project)
}

// Changing a parent and taking that back don't check history, as with edits and assignments.
func TestParentChangesNeverObserveHistory(t *testing.T) {
	var seq atomic.Int64
	seq.Store(5)
	body := func(end string) string {
		return `{"dataset_id":"` + dataset + `","data":{` + summary + `,"parent_id":null,"actions":[],"history_seq":` + fmt.Sprint(seq.Load()) + `}` + end
	}
	result := func(effects, token string) http.HandlerFunc {
		return func(w http.ResponseWriter, r *http.Request) {
			fmt.Fprint(w, body(`,"dry_run":false,"warnings":[],"effects":[`+effects+`],"undo_token":`+token+`}`))
		}
	}
	s := setup(t, map[string]http.HandlerFunc{
		cardPath:                       func(w http.ResponseWriter, r *http.Request) { fmt.Fprint(w, body("}")) },
		"POST " + cardPath + "/parent": result("", `null`),
		"POST " + cardPath + "/undo":   result(`{"code":"parent_undone","message":"Took back the parent."}`, `null`),
	})
	for _, session := range []string{"first", "second"} {
		s.invoke(session, "", nil, 0, "card", "view", card)
	}
	seq.Store(6) // Another user closes the card.
	// Repeating a change of parent saves nothing new, so it returns no Undo token.
	for range 2 {
		s.run(0, "card", "set-parent", card, project)
		s.run(7, "card", "reopen", card)
	}
	// The second session never saw the change that this token takes back.
	for _, session := range []string{"first", "second"} {
		got := s.invoke(session, "", nil, 0, "card", "undo", card, "--token", "specific")
		if !strings.Contains(got, "Parent: none") || strings.Contains(got, "Blocked by:") {
			t.Error(got)
		}
		s.invoke(session, "", nil, 7, "card", "reopen", card)
	}
}

// The response to an Undo of another link can carry a parent that someone else set since.
func TestUndoingAnotherLinkNeverObservesTheParent(t *testing.T) {
	for effect, line := range map[string]string{"blocker_undone": "Blocked by: none", "related_undone": "Related: none"} {
		var parent atomic.Value
		parent.Store("null")
		withParent := func(body string) string {
			return strings.Replace(body, summary, summary+`,"parent":"Unseen","parent_id":`+parent.Load().(string)+`,"history_seq":6`, 1)
		}
		s := setup(t, map[string]http.HandlerFunc{
			cardPath: func(w http.ResponseWriter, r *http.Request) {
				fmt.Fprint(w, withParent(`{"dataset_id":"`+dataset+`","data":{`+summary+`,"actions":[]}}`))
			},
			"POST " + cardPath + "/undo": func(w http.ResponseWriter, r *http.Request) {
				fmt.Fprint(w, strings.Replace(withParent(saved), `"effects":[]`, `"effects":[{"code":"`+effect+`","message":"Undone."}]`, 1))
			},
		})
		s.run(0, "card", "view", card)
		parent.Store(`"` + org + `"`) // Another user sets a parent.
		got := s.run(0, "card", "undo", card, "--token", "specific")
		if strings.Contains(got, "Parent:") || !strings.Contains(got, line) || strings.Count(got, ": none") != 1 {
			t.Errorf("%s: %s", effect, got)
		}
		s.run(7, "card", "set-parent", card, project)
	}
}

func TestAddAndRemoveBlocker(t *testing.T) {
	blocked := strings.Replace(saved, summary, summary+`,"blocker_count":1,"open_blocker_count":1,"history_seq":9007199254740993`, 1)
	var removals atomic.Int32
	keys := make(chan string, 2)
	s := setup(t, map[string]http.HandlerFunc{
		cardPath:                         reply(detail),
		"POST " + cardPath + "/blockers": mutation(t, `{"dataset_id":"`+dataset+`","blocker_id":"`+project+`"}`, 200, blocked),
		"DELETE " + cardPath + "/blockers/" + project: func(w http.ResponseWriter, r *http.Request) {
			keys <- r.Header.Get("Idempotency-Key")
			if removals.Add(1) == 1 {
				panic(http.ErrAbortHandler)
			}
			mutation(t, `{"dataset_id":"`+dataset+`"}`, 200, saved)(w, r)
		},
	})
	s.run(0, "status")
	if got := s.run(0, "card", "add-blocker", card, project); !strings.Contains(got, "\nBlocked by: 1 open of 1\n") {
		t.Error(got)
	}
	// Neither change checks history, so the card's was never read.
	s.run(7, "card", "reopen", card)
	s.run(8, "card", "remove-blocker", card, project)
	if got := s.run(0, "card", "remove-blocker", card, project); !strings.Contains(got, "Blocked by: none") {
		t.Error(got)
	}
	if first, retry := <-keys, <-keys; first == "" || first != retry {
		t.Errorf("unsafe retry: %q then %q", first, retry)
	}
}

func TestAddAndRemoveRelated(t *testing.T) {
	linked := strings.Replace(saved, summary, summary+`,"related_count":2,"parent_id":null,"history_seq":9007199254740993`, 1)
	s := setup(t, map[string]http.HandlerFunc{
		cardPath:                        reply(strings.Replace(detail, summary, summary+`,"parent_id":null`, 1)),
		"POST " + cardPath + "/related": mutation(t, `{"dataset_id":"`+dataset+`","related_id":"`+project+`"}`, 200, linked),
		"DELETE " + cardPath + "/related/" + project: mutation(t, `{"dataset_id":"`+dataset+`"}`, 200, saved),
	})
	s.run(0, "status")
	if got := s.run(0, "card", "add-related", card, project); !strings.Contains(got, "\nRelated: 2 cards\n") {
		t.Error(got)
	}
	// The response carried a history number and a parent that this output does not show.
	s.run(7, "card", "reopen", card)
	s.run(7, "card", "remove-parent", card)
	if got := s.run(0, "card", "remove-related", card, project); !strings.Contains(got, "Related: none") {
		t.Error(got)
	}
}

func TestReorderChild(t *testing.T) {
	s := setup(t, map[string]http.HandlerFunc{
		"/api/v1/cards/resolve":                  reply(page(`{"id":"`+org+`"}`, `null`)),
		"POST " + cardPath + "/children/reorder": mutation(t, `{"dataset_id":"`+dataset+`","child_id":"`+org+`","before_id":"`+project+`"}`, 200, saved),
	})
	s.run(0, "status")
	s.run(2, "card", "reorder-child", card, org)
	s.run(2, "card", "reorder-child", card, org, "--before", project, "--after", user)
	s.run(0, "card", "reorder-child", card, "sc-42", "--before", project)
}

func TestClaimNextChild(t *testing.T) {
	routes := nextRoutes()
	var claims atomic.Int32
	keys := make(chan string, 2)
	body := `{"dataset_id":"` + dataset + `","child_id":"` + org + `","eligible":[{"workflow_id":"` + user + `","status_ids":["` + org + `"]}]`
	claimed := strings.Replace(saved, `"assignee_id":null,"assignee":null`, `"assignee_id":"`+user+`","assignee":{"id":"`+user+`","name":"Ada"},"history_seq":9007199254740993`, 1)
	routes["POST "+cardPath+"/next-child/claim"] = func(w http.ResponseWriter, r *http.Request) {
		switch claims.Add(1) {
		case 1:
			mutation(t, body+`,"dry_run":true}`, 200, strings.Replace(claimed, `"dry_run":false`, `"dry_run":true`, 1))(w, r)
			return
		case 2:
			keys <- r.Header.Get("Idempotency-Key")
			panic(http.ErrAbortHandler)
		}
		keys <- r.Header.Get("Idempotency-Key")
		mutation(t, body+`}`, 200, claimed)(w, r)
	}
	s := setup(t, routes)
	s.run(0, "status")
	args := []string{"card", "claim-next", card, org, "--status", org}
	if got := s.run(0, append(args, "--dry-run")...); !strings.Contains(got, "nothing saved") || strings.Contains(got, "assigned to you") {
		t.Error(got)
	}
	s.run(8, args...)
	if got := s.run(0, args...); !strings.Contains(got, "Assignee: Ada\nClaimed for you, not started. Check it is still yours") {
		t.Error(got)
	}
	if first, retry := <-keys, <-keys; first == "" || first != retry {
		t.Errorf("unsafe retry: %q then %q", first, retry)
	}
	// Like an assignment, a claim does not check history.
	s.run(7, "card", "reopen", card)
}

func TestClaimAndUnassign(t *testing.T) {
	for _, tc := range []struct {
		args             []string
		original, target string
		code, exit       int
		response         string
	}{
		{[]string{"assign", card, "me", "--if-unassigned"}, `null`, `"` + user + `"`, 409, 7,
			`{"error":{"code":"field_conflict","message":"Already assigned","retryable":false}}`},
		{[]string{"unassign", card}, `"` + project + `"`, `null`, 200, 0, saved},
	} {
		s := setup(t, map[string]http.HandlerFunc{
			cardPath:                       reply(strings.Replace(detail, `"assignee_id":null`, `"assignee_id":"`+project+`"`, 1)),
			"POST " + cardPath + "/assign": mutation(t, `{"dataset_id":"`+dataset+`","original_assignee_id":`+tc.original+`,"assignee_id":`+tc.target+`}`, tc.code, tc.response),
		})
		s.run(0, "card", "view", card)
		got := s.run(tc.exit, append([]string{"--quiet", "--json", "card"}, tc.args...)...)
		if tc.exit == 7 && (!strings.Contains(got, "field_conflict") || !strings.Contains(got, `"retryable":false`)) {
			t.Error(got)
		}
	}
}

package main_test

import (
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestUnusableCacheStillShowsReads(t *testing.T) {
	s := setup(t, map[string]http.HandlerFunc{cardPath: reply(detail)})
	// Neither the macOS nor the XDG cache directory can be created.
	blocked := filepath.Join(s.dir, "blocked")
	for _, file := range []string{blocked, filepath.Join(s.dir, "Library")} {
		if err := os.WriteFile(file, nil, 0o600); err != nil {
			t.Fatal(err)
		}
	}
	env := []string{"XDG_CACHE_HOME=" + blocked}
	for _, args := range [][]string{{"auth", "status"}, {"card", "view", card}, {"card", "view", card, "--json"}} {
		out, diag, exit := s.capture(env, args...)
		if exit != 0 || !strings.Contains(out, "Test the printer") && !strings.Contains(out, "Ada") ||
			!strings.Contains(diag, "cache") {
			t.Errorf("%v: exit %d, %q %q", args, exit, out, diag)
		}
	}
}

func TestWorkflowNameUsesImpliedOrganisation(t *testing.T) {
	const other = "00000000-0000-4000-8000-000000000020"
	routes := directory()
	routes["/api/v1/workflows"] = func(w http.ResponseWriter, r *http.Request) {
		rows := `{"id":"` + user + `","name":"Issues","organisation_id":"` + org + `"}`
		if r.URL.Query().Get("organisation_id") != org {
			rows += `,{"id":"` + other + `","name":"Issues","organisation_id":"` + other + `"}`
		}
		fmt.Fprint(w, page(rows, `null`))
	}
	queries := make(chan string, 1)
	routes["/api/v1/cards"] = func(w http.ResponseWriter, r *http.Request) {
		queries <- r.URL.RawQuery
		fmt.Fprint(w, page("", `null`))
	}
	s := setup(t, routes)
	want := "project_id=" + project + "&workflow_id=" + user
	s.run(0, "card", "list", "--project", "Codaset", "--workflow", "Issues")
	if got := <-queries; got != want {
		t.Errorf("project: got %s", got)
	}
	s.git("init", "-q")
	s.git("remote", "add", "origin", "git@github.com:joelmoss/codaset.git")
	s.run(0, "card", "list", "--workflow", "Issues")
	if got := <-queries; got != want {
		t.Errorf("repository: got %s", got)
	}
}

func TestWorkflowViewChecksOrganisation(t *testing.T) {
	const other = "00000000-0000-4000-8000-000000000020"
	routes := directory()
	routes["/api/v1/workflows/"+user] = reply(`{"dataset_id":"` + dataset + `","data":{"id":"` + user + `","name":"Issues",
		"organisation_id":"` + org + `","movement":"free","statuses":[],"outcomes":[],"roles":[]}}`)
	s := setup(t, routes)
	s.run(0, "workflow", "view", user, "--org", org)
	if got := s.run(4, "workflow", "view", user, "--org", other, "--json"); !strings.Contains(got, "not_found") {
		t.Error(got)
	}
}

func TestTruncatedBodyIsANetworkFailure(t *testing.T) {
	s := setup(t, map[string]http.HandlerFunc{
		"/api/v1/cards": func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Content-Length", "1000")
			fmt.Fprint(w, `{"dataset_id":"`)
			w.(http.Flusher).Flush()
			panic(http.ErrAbortHandler)
		},
	})
	if got := s.run(8, "--json"); !strings.Contains(got, `"code":"network"`) || !strings.Contains(got, `"retryable":true`) {
		t.Error(got)
	}
}

func TestWorkflowShowsStatusLabels(t *testing.T) {
	routes := directory()
	routes["/api/v1/workflows/"+user] = reply(`{"dataset_id":"` + dataset + `","data":{"id":"` + user + `","name":"Issues",
		"organisation_id":"` + org + `","movement":"free","outcomes":[],"roles":[],"statuses":[
		{"id":"` + card + `","name":"Review","label":"Build · Review","category":"started","final":false,"closes_with_outcome_id":null,
			"allowed_destination_ids":null,"entry_roles":[],"requires_assignee":false,"card_limit":null,"card_limit_blocks":false},
		{"id":"` + dataset + `","name":"Review","label":"Ship · Review","category":"started","final":false,"closes_with_outcome_id":null,
			"allowed_destination_ids":null,"entry_roles":[],"requires_assignee":false,"card_limit":null,"card_limit_blocks":false}]}}`)
	s := setup(t, routes)
	got := s.run(0, "workflow", "view", user)
	if !strings.Contains(got, "Build · Review  "+card) || !strings.Contains(got, "Ship · Review  "+dataset) {
		t.Error(got)
	}
}

func TestActivityShowsRelocationDirection(t *testing.T) {
	s := setup(t, map[string]http.HandlerFunc{
		cardPath + "/activity": reply(page(`{"id":"`+project+`","created_at":"2026-05-04T00:00:00Z","actor":null,
			"action":"relocate","undo":false,"from_project_id":"`+project+`","from_project_name":"Codaset",
			"to_project_id":null,"to_project_name":null}`, `null`)),
	})
	if got := s.run(0, "card", "activity", card); !strings.Contains(got, "relocate Codaset → No project") {
		t.Error(got)
	}
}

func TestActivityNamesTheOtherCard(t *testing.T) {
	s := setup(t, map[string]http.HandlerFunc{
		cardPath + "/activity": reply(page(`{"id":"`+project+`","created_at":"2026-05-04T00:00:00Z","actor":null,
			"action":"set_parent","undo":false,"other_card_id":"`+project+`","other_card_title":"Rework booking",
			"former_parent_id":"`+project+`","former_parent_title":"Improve booking"}`, `null`)),
	})
	if got := s.run(0, "card", "activity", card); !strings.Contains(got, "set_parent Improve booking → Rework booking") {
		t.Error(got)
	}
}

func TestReadOnlyTokenExplainsMissingActions(t *testing.T) {
	s := setup(t, map[string]http.HandlerFunc{
		"/api/v1/context": reply(strings.Replace(identity, `"read","cards:write"`, `"read"`, 1)),
		cardPath:          reply(detail),
	})
	if got := s.run(0, "card", "actions", card); !strings.Contains(got, "cards:write") {
		t.Error(got)
	}
}

func TestPlainHTTPOnlyForLoopback(t *testing.T) {
	s := setup(t, nil)
	for _, host := range []string{"http://example.test", "http://10.0.0.1:3000", "http://localhost.example.test"} {
		out, diag, exit := s.capture([]string{"CODASET_HOST=" + host}, "auth", "status")
		if exit != 2 || !strings.Contains(diag, "HTTPS") || out != "" {
			t.Errorf("%s: exit %d %q", host, exit, diag)
		}
	}
	s.run(0, "auth", "status")
}

func TestPlainTextDropsInvisibleCharacters(t *testing.T) {
	s := setup(t, map[string]http.HandlerFunc{
		cardPath: reply(strings.Replace(detail, "Test the printer", `Test\u202e the\u200b printer\u2028`, 1)),
	})
	got := s.run(0, "card", "view", card)
	if !strings.Contains(got, "Test the printer") {
		t.Errorf("%q", got)
	}
	if json := s.run(0, "card", "view", card, "--json"); !strings.Contains(json, `\u202e`) && !strings.Contains(json, "\u202e") {
		t.Errorf("JSON must keep the original title: %q", json)
	}
}

func TestJSONErrorsAlsoOnStdout(t *testing.T) {
	s := setup(t, nil)
	for _, args := range [][]string{{"card", "missing", "--json=true"}, {"card", "list", "--limit", "0", "--json"}} {
		out, diag, exit := s.capture(nil, args...)
		var r struct{ Error struct{ Code string } }
		if exit != 2 || json.Unmarshal([]byte(out), &r) != nil || r.Error.Code != "invalid_arguments" || out != diag {
			t.Errorf("%v: exit %d %q %q", args, exit, out, diag)
		}
	}
}

func TestResetKeepsObservationForTheSameAccount(t *testing.T) {
	const next = "00000000-0000-4000-8000-000000000010"
	const operator = "00000000-0000-4000-8000-000000000011"
	withEmail := strings.Replace(identity, `"name":"Ada"`, `"name":"Ada","email":"Ada@Example.test"`, 1)
	responses := make(chan string, 3)
	responses <- withEmail
	responses <- strings.NewReplacer(dataset, next, user, operator, "Ada@", "ada@").Replace(withEmail)
	responses <- strings.NewReplacer(dataset, next, user, operator).Replace(withEmail)
	s := setup(t, map[string]http.HandlerFunc{
		"/api/v1/context": func(w http.ResponseWriter, r *http.Request) { fmt.Fprint(w, <-responses) },
	})
	s.run(0, "auth", "status")
	out, diag, exit := s.capture(nil, "auth", "status", "--json")
	if exit != 0 || !strings.Contains(out, `"dataset_changed":true`) {
		t.Errorf("reset hid the dataset change: %q %q", out, diag)
	}
	// Another session has observed nothing, so it is never told about a change.
	if out, _, _ := s.capture([]string{"CODASET_SESSION=second"}, "auth", "status", "--json"); strings.Contains(out, "dataset_changed") {
		t.Error(out)
	}
}

func TestParentAndChildren(t *testing.T) {
	first := `{"id":"` + org + `","title":"First","parent_id":"` + card + `"}`
	second := `{"id":"` + user + `","title":"Second","parent_id":"` + card + `"}`
	s := setup(t, map[string]http.HandlerFunc{
		cardPath: reply(`{"dataset_id":"` + dataset + `","data":{` + summary + `,"parent_id":"` + project + `","parent":"Improve booking",
			"child_count":3,"closed_child_count":1}}`),
		cardPath + "/children": reply(page(first+","+second, `"more"`)),
		"/api/v1/cards": func(w http.ResponseWriter, r *http.Request) {
			if r.URL.Query().Get("children") != "hidden" {
				t.Errorf("children should be hidden: %s", r.URL)
			}
			fmt.Fprint(w, page("", `null`))
		},
	})
	got := s.run(0, "card", "view", card)
	if !strings.Contains(got, "Parent: Improve booking ("+project+")\nChildren: 1 of 3 closed\n") {
		t.Error(got)
	}
	got = s.run(0, "card", "children", card)
	if !strings.HasPrefix(got, "Codaset · Children · 1 of 3 closed\n") || !strings.Contains(got, "Next cursor: more") ||
		strings.Index(got, "First") > strings.Index(got, "Second") {
		t.Error(got)
	}
	s.run(0, "card", "list", "--all-projects", "--hide-children")
	s.run(0, "search", "fish", "--hide-children")
}

func TestDependenciesAndRelatedCards(t *testing.T) {
	rows := reply(page(`{"id":"`+org+`","title":"Picker"}`, `null`))
	queries := make(chan string, 2)
	s := setup(t, map[string]http.HandlerFunc{
		cardPath: reply(`{"dataset_id":"` + dataset + `","data":{` + summary + `,
			"blocker_count":3,"open_blocker_count":1,"blocked_card_count":2,"related_count":1,
			"actions":[{"verb":"advance","status":"Doing","allowed":true,"needs_confirmation":true}]}}`),
		cardPath + "/blockers":      rows,
		cardPath + "/blocked-cards": rows,
		cardPath + "/related":       rows,
		"/api/v1/cards": func(w http.ResponseWriter, r *http.Request) {
			queries <- r.URL.Query().Get("blocked")
			fmt.Fprint(w, page("", `null`))
		},
	})
	got := s.run(0, "card", "view", card)
	if !strings.Contains(got, "\nBlocked by: 1 open of 3\nBlocks: 2 cards\nRelated: 1 card\n") || !strings.Contains(got, "advance Doing · needs a person to confirm") {
		t.Error(got)
	}
	for section, heading := range map[string]string{"blockers": "Blockers · 1 open of 3", "blocked-cards": "Blocked cards · 2", "related": "Related cards · 1"} {
		if got := s.run(0, "card", section, card); !strings.HasPrefix(got, "Codaset · "+heading+"\n") || !strings.Contains(got, "Picker") {
			t.Error(got)
		}
	}
	s.run(0, "card", "list", "--all-projects", "--blocked")
	s.run(0, "search", "fish", "--blocked=false")
	if yes, no := <-queries, <-queries; yes != "true" || no != "false" {
		t.Errorf("blocked filters: %q %q", yes, no)
	}
}

func TestCardNumbers(t *testing.T) {
	numbered := `{` + summary + `,"number":"HUE-3","parent_id":"` + project + `","parent":"Improve booking","parent_number":"CODA-1"}`
	routes := directory()
	routes["/api/v1/projects"] = reply(page(`{"id":"`+project+`","name":"Codaset","code":"CODA"}`, `null`))
	routes[cardPath] = reply(`{"dataset_id":"` + dataset + `","data":` + numbered + `}`)
	routes["/api/v1/cards/resolve"] = func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Query().Get("ref") {
		case "coda-12":
			fmt.Fprint(w, page(numbered, `null`))
		case "CODA-2":
			fmt.Fprint(w, page(`{"id":"`+org+`","number":"CODA-2","title":"Ours"},{"id":"`+user+`","number":"CODA-2","title":"Theirs"}`, `null`))
		default:
			t.Errorf("unexpected reference: %s", r.URL)
		}
	}
	s := setup(t, routes)
	got := s.run(0, "card", "view", "coda-12")
	for _, want := range []string{"HUE-3  (joelmoss/codaset#42)  Test the printer", "\nNumber: HUE-3\n", "\nParent: CODA-1 Improve booking (" + project + ")\n"} {
		if !strings.Contains(got, want) {
			t.Errorf("missing %q: %s", want, got)
		}
	}
	got = s.run(2, "card", "view", "CODA-2")
	if !strings.Contains(got, "Use the UUID") || !strings.Contains(got, "\n"+org+"  CODA-2  Ours") || !strings.Contains(got, "\n"+user+"  CODA-2  Theirs") {
		t.Error(got)
	}
	if got := s.run(2, "card", "view", "CODA-2", "--json"); !strings.Contains(got, `"candidates":{"data":[{`) {
		t.Error(got)
	}
	s.run(2, "card", "view", "12")
	if got := s.run(0, "project", "list"); !strings.Contains(got, "Codaset (CODA)  "+project) {
		t.Error(got)
	}
}

func TestActiveSinceFlag(t *testing.T) {
	queries := make(chan string, 2)
	s := setup(t, map[string]http.HandlerFunc{
		"/api/v1/cards": func(w http.ResponseWriter, r *http.Request) {
			queries <- r.URL.RawQuery
			fmt.Fprint(w, page("", `null`))
		},
	})
	s.run(0, "card", "list", "--all-projects", "--active-since", "2026-05-01T00:00:00Z")
	if got := <-queries; got != "active_since=2026-05-01T00%3A00%3A00Z" {
		t.Error(got)
	}
	s.run(0, "search", "fish", "--active-since", "2026-05-01T00:00:00+01:00")
	if got := <-queries; !strings.Contains(got, "active_since=2026-05-01T00%3A00%3A00%2B01%3A00") {
		t.Error(got)
	}
	s.run(2, "card", "list", "--active-since", "yesterday")
}

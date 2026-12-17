package main_test

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

const (
	dataset  = "00000000-0000-4000-8000-000000000001"
	user     = "00000000-0000-4000-8000-000000000002"
	identity = `{
		"user":{"id":"` + user + `","name":"Ada"},"client":"cli","scopes":["read","cards:write"],
		"environment":"test","disposable":true,"dataset_id":"` + dataset + `",
		"imported_at":"2026-05-04T00:00:00Z","categories":["triage"]
	}`
)

var binary string

func TestMain(m *testing.M) {
	dir, err := os.MkdirTemp("", "codaset-test")
	if err != nil {
		panic(err)
	}
	binary = filepath.Join(dir, "codaset")
	build := exec.Command("go", "build", "-o", binary, ".")
	build.Stderr = os.Stderr
	if err := build.Run(); err != nil {
		os.RemoveAll(dir)
		os.Exit(1)
	}
	result := m.Run()
	os.RemoveAll(dir)
	os.Exit(result)
}

type terminal struct {
	t         *testing.T
	dir, host string
}

func setup(t *testing.T, routes map[string]http.HandlerFunc) terminal {
	t.Helper()
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer synthetic" || r.Header.Get("X-Codaset-Client") != "cli" {
			t.Error("expected authenticated CLI request")
		}
		w.Header().Set("Content-Type", "application/json")
		if handler := routes[r.Method+" "+r.URL.Path]; handler != nil {
			handler(w, r)
			return
		}
		if r.Method != "GET" {
			t.Errorf("unexpected mutation: %s %s", r.Method, r.URL)
			http.NotFound(w, r)
			return
		}
		if handler := routes[r.URL.Path]; handler != nil {
			handler(w, r)
			return
		}
		if r.URL.Path == "/api/v1/context" {
			fmt.Fprint(w, identity)
			return
		}
		t.Errorf("unexpected request: %s", r.URL)
		http.NotFound(w, r)
	}))
	t.Cleanup(server.Close)
	return terminal{t, t.TempDir(), server.URL}
}

func (s terminal) run(exit int, args ...string) string {
	s.t.Helper()
	return s.input("", exit, args...)
}

func (s terminal) input(stdin string, exit int, args ...string) string {
	s.t.Helper()
	return s.invoke("first", stdin, nil, exit, args...)
}

func (s terminal) invoke(session, stdin string, stdout *os.File, exit int, args ...string) string {
	s.t.Helper()
	ctx, cancel := context.WithTimeout(s.t.Context(), 5*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, binary, args...)
	cmd.Stdin = strings.NewReader(stdin)
	cmd.Dir = s.dir
	cmd.Env = []string{"HOME=" + s.dir, "PATH=" + os.Getenv("PATH"), "CODASET_HOST=" + s.host, "CODASET_TOKEN=synthetic", "NO_COLOR=1"}
	if session != "" {
		cmd.Env = append(cmd.Env, "CODASET_SESSION="+session)
	}
	var out, diag bytes.Buffer
	cmd.Stdout = &out
	if stdout != nil {
		cmd.Stdout = stdout
	}
	cmd.Stderr = &diag
	if err := cmd.Run(); cmd.ProcessState == nil || cmd.ProcessState.ExitCode() != exit {
		s.t.Fatalf("%v: expected %d, got %v: %s %s", args, exit, err, &out, &diag)
	}
	if exit != 0 {
		// A --json failure repeats the same structured error on stdout for agents.
		if out.Len() != 0 && (out.String() != diag.String() || !strings.Contains(out.String(), `"error":{`)) {
			s.t.Fatalf("%v: stdout %q must repeat the JSON error %q", args, out.String(), diag.String())
		}
		out.Reset()
		out, diag = diag, out
	}
	if diag.Len() != 0 || strings.Contains(out.String(), "synthetic") || strings.Contains(out.String(), "\x1b") {
		s.t.Fatalf("unexpected output %q %q", out.String(), diag.String())
	}
	return out.String()
}

// capture runs the binary without asserting its streams. Later env entries override earlier ones.
func (s terminal) capture(env []string, args ...string) (string, string, int) {
	s.t.Helper()
	ctx, cancel := context.WithTimeout(s.t.Context(), 5*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, binary, args...)
	cmd.Dir = s.dir
	cmd.Env = append([]string{"HOME=" + s.dir, "PATH=" + os.Getenv("PATH"), "CODASET_HOST=" + s.host,
		"CODASET_TOKEN=synthetic", "NO_COLOR=1", "CODASET_SESSION=first"}, env...)
	var out, diag bytes.Buffer
	cmd.Stdout, cmd.Stderr = &out, &diag
	cmd.Run()
	if cmd.ProcessState == nil {
		s.t.Fatalf("%v did not run", args)
	}
	return out.String(), diag.String(), cmd.ProcessState.ExitCode()
}

func TestAuthStatus(t *testing.T) {
	s := setup(t, nil)
	output := s.run(0, "auth", "status")
	for _, want := range []string{"Codaset", s.host, "Ada", "test", "cards:write", "2026-05-04"} {
		if !strings.Contains(output, want) {
			t.Errorf("missing %s in %s", want, output)
		}
	}
	var result struct {
		Environment string
		Dataset     string `json:"dataset_id"`
		Data        struct{ Host string }
	}
	if err := json.Unmarshal([]byte(s.run(0, "auth", "status", "--json")), &result); err != nil || result.Environment != "test" || result.Dataset != dataset || result.Data.Host != s.host {
		t.Fatalf("status: %+v %v", result, err)
	}
}

func TestConfigurationAndUsage(t *testing.T) {
	s := setup(t, map[string]http.HandlerFunc{
		"/api/v1/context": func(w http.ResponseWriter, r *http.Request) {
			t.Error("usage should not require HTTP")
			w.WriteHeader(401)
		},
	})
	if output := s.run(0, "--help"); !strings.Contains(output, "CODASET_TOKEN") || !strings.Contains(output, "CODASET_HOST") {
		t.Error("missing setup help")
	}
	if output := s.run(0, "completion", "zsh"); !strings.Contains(output, "codaset") {
		t.Error("missing zsh completion")
	}
	s.run(2, "card", "list", "--view", "invalid")
	s.run(2, "card", "list", "--project=")
	s.run(2, "search", "   ")
}

const (
	org     = "00000000-0000-4000-8000-000000000003"
	project = "00000000-0000-4000-8000-000000000004"
	card    = "00000000-0000-4000-8000-000000000005"
	summary = `"id":"` + card + `","title":"Test the printer",
		"organisation_id":"` + org + `","organisation":"Develop with Style",
		"project":"Codaset","project_id":"` + project + `","workflow_id":"` + user + `",
		"status_id":"` + org + `","status":"Ready","category":"not_started","type":"bug",
		"creator_id":"` + user + `","assignee_id":null,"assignee":null,
		"activity_at":"2026-05-04T00:00:00Z","closed":false,"reference":"joelmoss/codaset#42",
		"source_url":"https://github.com/joelmoss/codaset/issues/42","url":"https://example.test/cards/` + card + `"`
)

func page(items string, cursor string) string {
	return `{"dataset_id":"` + dataset + `","data":[` + items + `],"next_cursor":` + cursor + `}`
}

func TestPersonalAndSearch(t *testing.T) {
	s := setup(t, map[string]http.HandlerFunc{
		"/api/v1/cards": func(w http.ResponseWriter, r *http.Request) {
			switch r.URL.RawQuery {
			case "view=assigned":
				fmt.Fprint(w, page("{"+summary+"}", `"A+/="`))
			case "cursor=A%2B%2F%3D&view=assigned":
				fmt.Fprint(w, page("", `null`))
			case "limit=3&search=red+%23tag":
				fmt.Fprint(w, page("", `null`))
			default:
				t.Errorf("unexpected query %s", r.URL)
			}
		},
	})
	output := s.run(0)
	for _, want := range []string{"Test the printer", "joelmoss/codaset#42", "Ready", "A+/="} {
		if !strings.Contains(output, want) {
			t.Errorf("missing %q in %s", want, output)
		}
	}
	output = s.run(0, "--json", "--paginate")
	if !strings.Contains(output, `"next_cursor":null`) || !strings.Contains(output, "Test the printer") {
		t.Error(output)
	}
	if output = s.run(0, "search", "red #tag", "--limit", "3", "--json"); !strings.Contains(output, `"data":[]`) {
		t.Error(output)
	}
}

func (s terminal) git(args ...string) {
	s.t.Helper()
	cmd := exec.Command("git", args...)
	cmd.Dir = s.dir
	cmd.Env = []string{"HOME=" + s.dir, "PATH=" + os.Getenv("PATH")}
	if out, err := cmd.CombinedOutput(); err != nil {
		s.t.Fatalf("%v %s", err, out)
	}
}

func directory() map[string]http.HandlerFunc {
	return map[string]http.HandlerFunc{
		"/api/v1/organisations": func(w http.ResponseWriter, r *http.Request) {
			fmt.Fprint(w, page(`{"id":"`+org+`","name":"Develop with Style","personal":false,"default_workflow_id":"`+user+`"}`, `null`))
		},
		"/api/v1/projects": func(w http.ResponseWriter, r *http.Request) {
			fmt.Fprint(w, page(`{"id":"`+project+`","name":"Codaset","organisation_id":"`+org+`","workflow_ids":["`+user+`"],"default_workflow_id":"`+user+`"}`, `null`))
		},
	}
}

func TestRepositoryScope(t *testing.T) {
	routes := directory()
	queries := make(chan string, 1)
	routes["/api/v1/cards"] = func(w http.ResponseWriter, r *http.Request) {
		queries <- r.URL.RawQuery
		fmt.Fprint(w, page("", `null`))
	}
	s := setup(t, routes)
	check := func(want string, args ...string) {
		t.Helper()
		s.run(0, args...)
		select {
		case got := <-queries:
			if got != want {
				t.Errorf("%v: got %s, want %s", args, got, want)
			}
		default:
			t.Fatalf("missing request for %v", args)
		}
	}
	s.git("init", "-q")
	s.git("remote", "add", "origin", "git@github.com:joelmoss/codaset.git")
	check("project_id="+project, "card", "list")
	s.git("remote", "set-url", "--add", "origin", "git@github.com:joelmoss/workroom.git")
	check("", "card", "list")
	s.run(2, "card", "view", "42")
	s.git("remote", "set-url", "--delete", "origin", "workroom")
	check("view=assigned")
	check("search=fish", "search", "fish")
	check("organisation_id="+org, "card", "list", "--org", "Develop with Style")
	check("project_id="+user, "card", "list", "--project", user)
	check("assignee_id=none&closed=false&creator_id=me&project_id=none&type=bug&view=waiting", "card", "list", "--no-project", "--unassigned", "--creator", "me", "--closed=false", "--type", "bug", "--view", "waiting")
	check("", "card", "list", "--all-projects")
	if got := s.run(0, "status"); !strings.Contains(got, "joelmoss/codaset") || !strings.Contains(got, "test") {
		t.Error(got)
	}
	s.git("remote", "set-url", "origin", "https://github.com/unknown/codaset.git")
	check("", "card", "list")
	s.run(2, "card", "list", "--project", "Codaset", "--no-project")
}

func reply(body string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) { fmt.Fprint(w, body) }
}

func TestCardReferences(t *testing.T) {
	s := setup(t, map[string]http.HandlerFunc{
		"/api/v1/cards/resolve": func(w http.ResponseWriter, r *http.Request) {
			switch r.URL.Query().Get("ref") {
			case "codaset#42":
				fmt.Fprint(w, page("{"+summary+"}", `"more"`))
			case "joelmoss/codaset#42":
				fmt.Fprint(w, page("{"+summary+"}", `null`))
			default:
				t.Errorf("bad reference %s", r.URL)
			}
		},
		"/api/v1/cards/" + card: reply(`{"dataset_id":"` + dataset + `","data":{` + summary + `,
			"description":"Print in colour","history_seq":9007199254740993,
			"creator":{"id":"` + user + `","name":"Ada"},"workflow":"Issues",
			"outcome_id":null,"outcome":null,"closed_by":null,"closed_at":null,
			"created_at":"2026-05-04T00:00:00Z","updated_at":"2026-05-04T00:00:00Z",
			"source":{"provider":"github","scope":"joelmoss/codaset","external_id":"42",
				"source_created_at":null,"source_updated_at":null,"source_closed_at":null},
			"comment_count":3,"actions":[{"verb":"advance","status_id":"` + user + `",
				"status":"Printing","current":false,"allowed":false,"warnings":[],
				"refusal":{"code":"full","message":"Tray full"}}]}}`),
		"/api/v1/cards/" + card + "/comments": reply(page(`{
			"id":"`+org+`","card_id":"`+card+`","body":"Use A4","created_at":"2026-05-04T00:00:00Z",
			"updated_at":"2026-05-04T00:00:00Z","edited_at":null,
			"author":{"id":"`+user+`","name":"Ada"},"editable":false}`, `"next-comments"`)),
		"/api/v1/cards/" + card + "/activity": reply(page(`{
			"id":"`+project+`","created_at":"2026-05-04T00:00:00Z","actor":null,
			"action":"import","provider":"github","undo":false}`, `"next-events"`)),
	})
	s.run(2, "card", "view", "42")
	if got := s.run(2, "card", "view", "codaset#42", "--json"); !strings.Contains(got, "ambiguous") {
		t.Error(got)
	}
	s.git("init", "-q")
	s.git("remote", "add", "origin", "https://github.com/joelmoss/codaset.git")
	got := s.run(0, "card", "view", "42", "--comments", "--activity")
	if !strings.Contains(got, "Unassigned") || !strings.Contains(got, "Ada") {
		t.Error(got)
	}
	if link := s.run(0, "card", "view", card, "--source", "--json"); !strings.Contains(link, `"url":"https://github.com/joelmoss/codaset/issues/42"`) {
		t.Error(link)
	}
	if link := s.run(0, "card", "view", card, "--web", "--json"); !strings.Contains(link, `"url":"https://example.test/cards/`) {
		t.Error(link)
	}
	for _, want := range []string{"Print in colour", "Tray full", "Printing", "3 comments", "Use A4", "import", "next-events", "next-comments"} {
		if !strings.Contains(got, want) {
			t.Errorf("missing %s in %s", want, got)
		}
	}
	got = s.run(0, "card", "view", card, "--comments", "--activity", "--json")
	for _, want := range []string{`"history_seq":9007199254740993`, `"next_cursor":"next-comments"`, `"next_cursor":"next-events"`} {
		if !strings.Contains(got, want) {
			t.Errorf("missing %s in %s", want, got)
		}
	}
	if got = s.run(0, "card", "actions", card); !strings.Contains(got, "Tray full") {
		t.Error(got)
	}
	if got = s.run(0, "card", "comments", card); !strings.Contains(got, "Use A4") {
		t.Error(got)
	}
	if got = s.run(0, "card", "activity", card); !strings.Contains(got, "github") {
		t.Error(got)
	}
	s.git("remote", "set-url", "origin", "git@github.com:harleytherapy/london.git")
	s.run(2, "card", "view", "42")
}

func TestDirectory(t *testing.T) {
	routes := directory()
	routes["/api/v1/organisations/"+org+"/members"] = reply(page(`{"id":"`+user+`","name":"Ada"}`, `null`))
	routes["/api/v1/workflows"] = reply(page(`{"id":"`+user+`","name":"Issues","organisation_id":"`+org+`"}`, `null`))
	routes["/api/v1/workflows/"+user] = reply(`{"dataset_id":"` + dataset + `","data":{
		"id":"` + user + `","name":"Issues","organisation_id":"` + org + `",
		"movement":"restricted",
		"statuses":[{"id":"` + card + `","name":"Reviewed","label":"Reviewed",
			"allowed_destination_ids":["` + dataset + `"],"entry_roles":[],"requires_assignee":false,"card_limit":null,"card_limit_blocks":false,
			"category":"done","final":true,"closes_with_outcome_id":null},
			{"id":"` + dataset + `","name":"Deployed","label":"Deployed",
			"allowed_destination_ids":[],"entry_roles":[{"id":"` + org + `","name":"Release"}],"requires_assignee":true,"card_limit":2,"card_limit_blocks":true,
			"category":"done","final":true,"closes_with_outcome_id":"` + project + `"}],
		"outcomes":[{"id":"` + project + `","name":"Success","success":true}],
		"roles":[{"id":"` + user + `","name":"Reviewer"}]}}`)
	s := setup(t, routes)
	for _, cmd := range [][]string{{"org", "list"}, {"project", "list", "--org", org}, {"workflow", "list"}, {"org", "view", "Develop with Style"}, {"project", "view", "Codaset"}} {
		if !strings.Contains(s.run(0, cmd...), "00000000-") {
			t.Errorf("missing UUID for %v", cmd)
		}
	}
	s.run(2, "member", "list")
	if !strings.Contains(s.run(0, "member", "list", "--org", "Develop with Style"), "Ada") {
		t.Error("missing member")
	}
	got := s.run(0, "workflow", "view", "Issues")
	for _, want := range []string{"restricted", "moves to: Deployed", "requires assignee", "one of: Release", "limit 2 per project (blocks)"} {
		if !strings.Contains(got, want) {
			t.Errorf("missing %q: %s", want, got)
		}
	}
	if !strings.Contains(got, "Reviewed") || strings.Index(got, "Reviewed") >= strings.Index(got, "Deployed") || strings.Count(got, "closes as Success") != 1 || !strings.Contains(got, "Reviewer") || !strings.Contains(got, "done") {
		t.Error(got)
	}
}

func TestErrors(t *testing.T) {
	for status, exit := range map[int]int{401: 3, 403: 5, 404: 4, 409: 7, 422: 6, 429: 8, 503: 8} {
		s := setup(t, map[string]http.HandlerFunc{
			"/api/v1/cards": func(w http.ResponseWriter, r *http.Request) {
				w.WriteHeader(status)
				fmt.Fprintf(w, `{"error":{"code":"server_code","message":"Explanation","retryable":%t}}`, status == 503)
			},
		})
		got := s.run(exit, "--json", "--quiet")
		var r struct {
			Error struct {
				Code, Message, Next string
				Retryable           bool
			}
		}
		if err := json.Unmarshal([]byte(got), &r); err != nil || r.Error.Code != "server_code" || r.Error.Message != "Explanation" || r.Error.Retryable != (status == 503) || r.Error.Next == "" {
			t.Error(got)
		}
	}
	s := setup(t, nil)
	for _, args := range [][]string{{"card", "missing"}, {"card", "view"}, {"card", "list", "--limit", "101"}, {"card", "list", "--view", "typo"}, {"auth", "--token", "bad-argument"}} {
		got := s.run(2, append(args, "--json")...)
		if !strings.Contains(got, "invalid_arguments") || strings.Contains(got, "bad-argument") {
			t.Error(got)
		}
	}
}

func TestResetDuringRead(t *testing.T) {
	s := setup(t, map[string]http.HandlerFunc{
		"/api/v1/cards": func(w http.ResponseWriter, r *http.Request) {
			if r.URL.Query().Get("cursor") == "more" {
				fmt.Fprint(w, strings.Replace(page("", `null`), dataset, org, 1))
				return
			}
			fmt.Fprint(w, page("{"+summary+"}", `"more"`))
		},
	})
	if got := s.run(7, "--json", "--paginate"); !strings.Contains(got, "stale_dataset") || strings.Contains(got, "printer") {
		t.Error(got)
	}
}

func TestReadRefreshesObservedDataset(t *testing.T) {
	responses := make(chan string, 4)
	responses <- identity
	responses <- strings.ReplaceAll(strings.ReplaceAll(identity, dataset, org), user, project)
	responses <- strings.ReplaceAll(identity, dataset, org)
	responses <- strings.ReplaceAll(identity, dataset, org)
	s := setup(t, map[string]http.HandlerFunc{
		"/api/v1/context": func(w http.ResponseWriter, r *http.Request) { fmt.Fprint(w, <-responses) },
	})
	for _, changed := range []bool{false, false, true, false} {
		got := s.run(0, "auth", "status", "--json")
		if strings.Contains(got, `"dataset_changed":true`) != changed {
			t.Errorf("expected changed=%v: %s", changed, got)
		}
	}
}

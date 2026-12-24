package main_test

import (
	"encoding/json"
	"fmt"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
)

// text returns the only text content of a successful or failed tool call.
func (p *peer) text(name string, args object) (object, string) {
	p.t.Helper()
	result, ok := p.request("tools/call", object{"name": name, "arguments": args})["result"].(object)
	if !ok {
		p.t.Fatalf("%s: no result", name)
	}
	content := result["content"].([]any)
	if len(content) != 1 {
		p.t.Fatalf("%s: %v", name, result)
	}
	return result, content[0].(object)["text"].(string)
}

func TestMCPAmbiguousCandidatesInText(t *testing.T) {
	p := mcpFixture(t, map[string]http.HandlerFunc{
		"/api/v1/cards/resolve": reply(page("{"+summary+`},{"id":"`+project+`","title":"Shorter","reference":"joelmoss/other#42"}`, `null`)),
	}).connect("--read-only")
	result, text := p.text("get_card", object{"ref": "codaset#42"})
	if result["isError"] != true {
		t.Fatal(result)
	}
	for _, want := range []string{card, "Test the printer", project, "Shorter", "joelmoss/other#42"} {
		if !strings.Contains(text, want) {
			t.Errorf("candidate text lacks %q: %s", want, text)
		}
	}
}

func TestMCPDatasetChangedFlag(t *testing.T) {
	const replacement = "00000000-0000-4000-8000-000000000099"
	var reset atomic.Bool
	p := mcpFixture(t, map[string]http.HandlerFunc{
		"/api/v1/context": func(w http.ResponseWriter, r *http.Request) {
			body := strings.Replace(identity, `"cli"`, `"mcp"`, 1)
			if reset.Load() {
				body = strings.Replace(body, dataset, replacement, 1)
			}
			fmt.Fprint(w, body)
		},
	}).connect("--read-only")
	if data := p.call("get_context", object{}); data["dataset_changed"] != nil {
		t.Fatal(data)
	}
	reset.Store(true)
	result, text := p.text("get_context", object{})
	data := result["structuredContent"].(object)
	if data["dataset_changed"] != true || data["dataset_id"] != replacement || !strings.Contains(text, "Dataset changed") {
		t.Fatal(result)
	}
}

func TestMCPLaunchRetriesTransientFailures(t *testing.T) {
	var attempts atomic.Int32
	p := mcpFixture(t, map[string]http.HandlerFunc{
		"/api/v1/context": func(w http.ResponseWriter, r *http.Request) {
			if attempts.Add(1) <= 2 {
				w.WriteHeader(503)
				fmt.Fprint(w, `{"error":{"code":"unavailable","message":"Try later.","retryable":true}}`)
				return
			}
			fmt.Fprint(w, strings.Replace(identity, `"cli"`, `"mcp"`, 1))
		},
	}).connect("--read-only")
	tools := p.request("tools/list", object{})["result"].(object)["tools"].([]any)
	if len(tools) == 0 || attempts.Load() < 3 {
		t.Fatalf("registered %d tools after %d context attempts", len(tools), attempts.Load())
	}
}

func TestMCPTextIncludesServerFields(t *testing.T) {
	long := strings.Repeat("⚙", 9000) + "End"
	p := mcpFixture(t, map[string]http.HandlerFunc{
		"/api/v1/cards/" + card: reply(`{"dataset_id":"` + dataset + `","data":{` + summary + `,
			"description":"Print in colour","history_seq":9007199254740993,"comment_count":2,
			"actions":[{"verb":"pause","allowed":true},{"verb":"advance","allowed":false}]}}`),
		"/api/v1/cards/" + project: reply(`{"dataset_id":"` + dataset + `","data":{` + strings.Replace(summary, card, project, 1) +
			`,"description":"` + long + `","history_seq":3}}`),
		"/api/v1/cards":                       reply(page("{"+strings.Replace(summary, "Test the printer", strings.Repeat("x", 600), 1)+"}", `null`)),
		"/api/v1/cards/" + card + "/comments": reply(page(`{"id":"`+org+`","body":"`+long+`"}`, `null`)),
	}).connect()

	_, text := p.text("get_context", object{})
	for _, want := range []string{dataset, user, "cards:write", "Ada"} {
		if !strings.Contains(text, want) {
			t.Errorf("get_context text lacks %q: %s", want, text)
		}
	}
	_, text = p.text("get_card", object{"ref": card})
	for _, want := range []string{card, dataset, "9007199254740993", "pause", "advance", "Print in colour"} {
		if !strings.Contains(text, want) {
			t.Errorf("get_card text lacks %q: %s", want, text)
		}
	}
	_, text = p.text("get_card", object{"ref": project})
	if !strings.Contains(text, project) || !strings.Contains(text, "truncated") || !strings.Contains(text, "description") || len(text) > 12000 {
		t.Errorf("long description needs an explicit marker in bounded text (%d bytes)", len(text))
	}
	_, text = p.text("list_cards", object{})
	if !strings.Contains(text, card) || !strings.Contains(text, "truncated") {
		t.Errorf("list_cards text needs ids and a truncation marker: %s", text)
	}
	_, text = p.text("list_comments", object{"ref": card})
	if !strings.Contains(text, org) || !strings.Contains(text, "truncated") {
		t.Errorf("list_comments text needs ids and a truncation marker: %.300s", text)
	}
}

func TestMCPParentAndChildren(t *testing.T) {
	long := strings.Repeat("x", 600)
	p := mcpFixture(t, map[string]http.HandlerFunc{
		"/api/v1/cards/resolve": reply(page("{"+summary+"}", `null`)),
		cardPath: reply(`{"dataset_id":"` + dataset + `","data":{` + summary + `,"parent_id":"` + project + `","parent":"Improve booking",
			"child_count":3,"closed_child_count":1}}`),
		cardPath + "/children": func(w http.ResponseWriter, r *http.Request) {
			if r.URL.RawQuery != "limit=10" {
				t.Errorf("children query: %s", r.URL)
			}
			fmt.Fprint(w, page(`{"id":"`+org+`","title":"First"},{"id":"`+user+`","title":"`+long+`"}`, `"A+/="`))
		},
	}).connect("--read-only")
	_, text := p.text("get_card", object{"ref": card})
	for _, want := range []string{"\nParent: \"Improve booking\"  " + project, "\nChildren: 1 of 3 closed. Call list_children with ref " + card} {
		if !strings.Contains(text, want) {
			t.Errorf("get_card text lacks %q: %s", want, text)
		}
	}
	result, text := p.text("list_children", object{"ref": "codaset#42"})
	data := result["structuredContent"].(object)
	rows := data["data"].([]any)
	next := "Call list_children again with ref " + card + " and cursor set to next_cursor."
	if rows[0].(object)["id"] != org || len(rows[1].(object)["title"].(string)) != 512 || data["next"] != next ||
		!strings.Contains(text, next+" Cursor: A+/=") {
		t.Errorf("children: %v %s", data, text)
	}
}

func TestMCPDependenciesAndRelatedCards(t *testing.T) {
	rows := reply(page(`{"id":"`+org+`","title":"Picker"}`, `"more"`))
	p := mcpFixture(t, map[string]http.HandlerFunc{
		cardPath: reply(`{"dataset_id":"` + dataset + `","data":{` + summary + `,
			"blocker_count":3,"open_blocker_count":1,"blocked_card_count":1,"related_count":2,
			"actions":[{"verb":"advance","allowed":true,"needs_confirmation":true}]}}`),
		cardPath + "/blockers":      rows,
		cardPath + "/blocked-cards": rows,
		cardPath + "/related":       rows,
	}).connect("--read-only")
	_, text := p.text("get_card", object{"ref": card})
	for _, want := range []string{
		"\nBlocked by: 1 open of 3. Call list_blockers with ref " + card + " to read them.",
		"\nBlocks: 1 card. Call list_blocked_cards with ref " + card + " to read them." +
			"\nRelated: 2 cards. Call list_related with ref " + card + " to read them.",
		"\n  advance · allowed · needs a person to confirm",
	} {
		if !strings.Contains(text, want) {
			t.Errorf("get_card text lacks %q: %s", want, text)
		}
	}
	for _, tool := range []string{"list_blockers", "list_blocked_cards", "list_related"} {
		_, text := p.text(tool, object{"ref": card})
		if !strings.Contains(text, "Picker") || !strings.Contains(text, "Call "+tool+" again with ref "+card+" and cursor set to next_cursor. Cursor: more") {
			t.Errorf("%s: %s", tool, text)
		}
	}
}

func TestMCPFindNextChild(t *testing.T) {
	ready := []object{{"workflow_id": user, "status_ids": []string{org}, "start_status_id": project}}
	var none atomic.Bool
	s := mcpFixture(t, map[string]http.HandlerFunc{
		"/api/v1/cards/resolve": reply(page("{"+summary+"}", `null`)),
		cardPath:                reply(detail),
		"POST " + cardPath + "/next-child": func(w http.ResponseWriter, r *http.Request) {
			findRequest(t, r, `{"dataset_id":"`+dataset+`","eligible":[{"workflow_id":"`+user+`","status_ids":["`+org+`"],"start_status_id":"`+project+`"}]}`)
			if none.Load() {
				fmt.Fprint(w, noNextChild)
				return
			}
			fmt.Fprint(w, nextChild)
		},
	})
	p := s.connect("--read-only")
	args := object{"ref": "codaset#42", "eligible": ready}
	result, text := p.text("find_next_child", args)
	_, detail := p.text("get_card", object{"ref": card})
	if want := "Next child: joelmoss/codaset#42\n" + detail + "\nSkipped: 1 is assigned."; text != want {
		t.Errorf("want %s, got %s", want, text)
	}
	if data := result["structuredContent"].(object); data["data"].(object)["id"] != card || len(data["skipped"].([]any)) != 1 || data["environment"] != "test" {
		t.Error(data)
	}
	none.Store(true)
	result, text = p.text("find_next_child", args)
	if result["isError"] == true || text != noNextChildText {
		t.Error(text)
	}
	response := p.request("tools/call", object{"name": "find_next_child", "arguments": object{"ref": card, "eligible": []object{}}})
	if fmt.Sprint(response["error"].(object)["code"]) != "-32602" {
		t.Error(response)
	}
}

func TestMCPCardNumbers(t *testing.T) {
	numbered := `{` + summary + `,"number":"HUE-3","parent_id":"` + project + `","parent":"Improve booking","parent_number":"CODA-1"}`
	name := strings.Repeat("x", 200)
	p := mcpFixture(t, map[string]http.HandlerFunc{
		"/api/v1/projects": reply(page(`{"id":"`+project+`","name":"`+name+`","code":"CODA"}`, `null`)),
		cardPath:           reply(`{"dataset_id":"` + dataset + `","data":` + numbered + `}`),
		"/api/v1/cards/resolve": func(w http.ResponseWriter, r *http.Request) {
			if r.URL.Query().Get("ref") == "coda-12" {
				fmt.Fprint(w, page(numbered, `null`))
				return
			}
			fmt.Fprint(w, page(`{"id":"`+org+`","number":"CODA-2","title":"Ours"},{"id":"`+user+`","number":"CODA-2","title":"Theirs"}`, `null`))
		},
		"POST " + cardPath + "/reopen": reply(strings.Replace(saved, summary, summary+`,"number":"HUE-3"`, 1)),
	}).connect()
	result, text := p.text("get_card", object{"ref": "coda-12"})
	for _, want := range []string{"HUE-3  (joelmoss/codaset#42)", "\nNumber: HUE-3\norganisation_id", "\nParent: CODA-1 \"Improve booking\" (" + project + ")"} {
		if !strings.Contains(text, want) {
			t.Errorf("missing %q: %s", want, text)
		}
	}
	if row := result["structuredContent"].(object)["data"].(object); row["number"] != "HUE-3" || row["parent_number"] != "CODA-1" {
		t.Error(row)
	}
	result, text = p.text("get_card", object{"ref": "CODA-2"})
	if candidates := result["structuredContent"].(object)["candidates"].(object)["data"].([]any); result["isError"] != true || len(candidates) != 2 ||
		!strings.Contains(text, "Use the UUID") || !strings.Contains(text, org+"  CODA-2  Ours") {
		t.Error(text)
	}
	if _, text := p.text("list_projects", object{}); !strings.Contains(text, "x (CODA)  "+project+`"`) {
		t.Error(text)
	}
	if _, text := p.text("reopen_card", object{"dataset_id": dataset, "card_id": card, "expected_history_seq": 1}); !strings.Contains(text, "ID: "+card+" · Number: HUE-3 · Dataset: ") {
		t.Error(text)
	}
}

func TestMCPPerFieldTextOffsets(t *testing.T) {
	title := strings.Repeat("t", 9000) + "Title end"
	description := strings.Repeat("d", 10000) + "Description end"
	short, longer := strings.Repeat("a", 9000)+"A end", strings.Repeat("b", 12000)+"B end"
	p := mcpFixture(t, map[string]http.HandlerFunc{
		"/api/v1/cards/" + card: reply(`{"dataset_id":"` + dataset + `","data":{` + strings.Replace(summary, `"Test the printer"`, `"`+title+`"`, 1) +
			`,"description":"` + description + `"}}`),
		"/api/v1/cards/" + card + "/comments": reply(page(`{"id":"`+org+`","body":"`+short+`"},{"id":"`+project+`","body":"`+longer+`"}`, `null`)),
	}).connect("--read-only")
	first := p.call("get_card", object{"ref": card})["data"].(object)
	offsets, _ := first["next_text_offsets"].(object)
	if offsets["title"] == nil || offsets["description"] == nil {
		t.Fatalf("expected per-field continuations, got %v", first["next_text_offsets"])
	}
	next := p.call("get_card", object{"ref": card, "text_offsets": object{"description": offsets["description"]}})["data"].(object)
	if next["title"] != first["title"] || first["description"].(string)+next["description"].(string) != description {
		t.Error("continuing the description moved the title or lost description text")
	}
	rows := p.call("list_comments", object{"ref": card})["data"].([]any)
	a, b := rows[0].(object), rows[1].(object)
	cont := b["next_text_offsets"].(object)
	rows = p.call("list_comments", object{"ref": card, "text_offsets": cont})["data"].([]any)
	if rows[0].(object)["body"] != a["body"] || b["body"].(string)+rows[1].(object)["body"].(string) != longer {
		t.Error("continuing one comment moved another or lost text")
	}
}

func TestMCPFollowingCardOffsetsFinishes(t *testing.T) {
	title, description := strings.Repeat("t", 9000), strings.Repeat("d", 17000)
	p := mcpFixture(t, map[string]http.HandlerFunc{
		"/api/v1/cards/" + card: reply(`{"dataset_id":"` + dataset + `","data":{` + strings.Replace(summary, `"Test the printer"`, `"`+title+`"`, 1) +
			`,"description":"` + description + `"}}`),
	}).connect("--read-only")
	var gotTitle, gotDescription string
	args, pages := object{"ref": card}, 0
	for ; pages < 5; pages++ {
		row := p.call("get_card", args)["data"].(object)
		gotTitle += row["title"].(string)
		gotDescription += row["description"].(string)
		next, ok := row["next_text_offsets"].(object)
		if !ok {
			break
		}
		args = object{"ref": card, "text_offsets": next}
	}
	if pages+1 != 3 || gotTitle != title || gotDescription != description {
		t.Errorf("pages %d, title %d chars, description %d chars", pages+1, len(gotTitle), len(gotDescription))
	}
}

func TestMCPCardTextCountsAllActivityWithMoves(t *testing.T) {
	p := mcpFixture(t, map[string]http.HandlerFunc{
		"/api/v1/cards/" + card:               reply(`{"dataset_id":"` + dataset + `","data":{` + summary + `}}`),
		"/api/v1/cards/" + card + "/activity": reply(page(`{"id":"`+org+`","action":"comment"},{"id":"`+project+`","action":"comment"}`, `null`)),
	}).connect("--read-only")
	result, text := p.text("get_card", object{"ref": card, "include": []string{"activity", "moves"}})
	if !strings.Contains(text, "activity: 2 on this page") {
		t.Errorf("text should count every activity row: %s", text)
	}
	if moves, _ := result["structuredContent"].(object)["data"].(object)["moves"].(object)["data"].([]any); len(moves) != 0 {
		t.Errorf("moves %v", moves)
	}
}

// numbered builds text in which any skipped or repeated character changes the result.
func numbered(prefix string, n int) string {
	var b strings.Builder
	for i := 0; b.Len() < n; i++ {
		fmt.Fprintf(&b, "%s%05d|", prefix, i)
	}
	return b.String()[:n] + "<END>"
}

var continuation = regexp.MustCompile(`text_offsets \{("(?:[^"\\]|\\.)*"): (\d+)\}`)

// follow reads one field by text alone: it takes the quoted excerpt after label and
// repeats the request with the printed text_offsets until no instruction remains.
func follow(t *testing.T, p *peer, tool string, args object, label, key string) string {
	t.Helper()
	var got strings.Builder
	offsets := object{}
	for range 20 {
		args["text_offsets"] = offsets
		_, text := p.text(tool, args)
		at := strings.Index(text, label)
		if at < 0 {
			t.Errorf("no %q in %.200s", label, text)
			return got.String()
		}
		quoted, err := strconv.QuotedPrefix(text[at+len(label):])
		if err != nil {
			t.Error(err)
			return got.String()
		}
		excerpt, _ := strconv.Unquote(quoted)
		got.WriteString(excerpt)
		next := ""
		for _, m := range continuation.FindAllStringSubmatch(text, -1) {
			if name, _ := strconv.Unquote(m[1]); name == key {
				next = m[2]
			}
		}
		if next == "" {
			return got.String()
		}
		offsets = object{key: json.Number(next)}
	}
	t.Errorf("%s %s: instructions never ended", tool, key)
	return got.String()
}

func TestMCPTextContinuations(t *testing.T) {
	title, short, long := numbered("t", 2500), numbered("s", 5006), numbered("d", 9500)
	body := numbered("c", 9500)
	cardWith := func(id, description string) string {
		return `{"dataset_id":"` + dataset + `","data":{` + strings.NewReplacer(card, id, `"Test the printer"`, `"`+title+`"`).Replace(summary) +
			`,"description":"` + description + `","history_seq":1}}`
	}
	p := mcpFixture(t, map[string]http.HandlerFunc{
		"/api/v1/cards/" + card:               reply(cardWith(card, short)),
		"/api/v1/cards/" + project:            reply(cardWith(project, long)),
		"/api/v1/cards/" + card + "/comments": reply(page(`{"id":"`+org+`","body":"Short one"},{"id":"`+user+`","body":"`+body+`"}`, `null`)),
	}).connect("--read-only")
	for _, tc := range []struct {
		tool, ref, label, key, want string
	}{
		{"get_card", card, "Description: ", "description", short},
		{"get_card", project, "Description: ", "description", long},
		{"get_card", card, "Title: ", "title", title},
		{"list_comments", card, "Comment " + user + ": ", user, body},
	} {
		if got := follow(t, p, tc.tool, object{"ref": tc.ref}, tc.label, tc.key); got != tc.want {
			t.Errorf("%s %s: read %d of %d characters by text (ends %q)", tc.tool, tc.key, len(got), len(tc.want), got[max(0, len(got)-20):])
		}
	}
}

// Fields continued from different offsets have no single shared offset to report.
func TestMCPSharedTextOffset(t *testing.T) {
	long := numbered("x", 9000)
	p := mcpFixture(t, map[string]http.HandlerFunc{
		"/api/v1/cards/" + card: reply(`{"dataset_id":"` + dataset + `","data":{` + strings.Replace(summary, `"Test the printer"`, `"`+long+`"`, 1) +
			`,"description":"` + long + `"}}`),
	}).connect("--read-only")
	row := p.call("get_card", object{"ref": card, "text_offsets": object{"description": 8192}})["data"].(object)
	applied := row["text_offsets"].(object)
	if row["text_offset"] != nil || fmt.Sprint(applied["description"]) != "8192" || fmt.Sprint(applied["title"]) != "0" {
		t.Errorf("text_offset %v, text_offsets %v", row["text_offset"], applied)
	}
	// A shared continuation would move fields that started elsewhere; next_text_offsets remains.
	if row["next_text_offset"] != nil || fmt.Sprint(row["next_text_offsets"].(object)["title"]) != "8192" {
		t.Errorf("next_text_offset %v, next_text_offsets %v", row["next_text_offset"], row["next_text_offsets"])
	}
	if same := p.call("get_card", object{"ref": card, "text_offset": 100})["data"].(object); fmt.Sprint(same["text_offset"]) != "100" {
		t.Errorf("shared text_offset lost: %v", same["text_offset"])
	}
}

package main_test

import (
	"encoding/json"
	"fmt"
	"net/http"
	"reflect"
	"strings"
	"sync/atomic"
	"testing"
)

const (
	secondWorkflow = "00000000-0000-4000-8000-000000000020"
	secondReady    = "00000000-0000-4000-8000-000000000021"
	secondStart    = "00000000-0000-4000-8000-000000000022"

	nextChild = `{"dataset_id":"` + dataset + `","data":{` + summary + `,"description":null,"history_seq":9007199254740993,"actions":[]},
		"skipped":[{"reason":"assigned","count":1,"message":"1 is assigned."}],"workflows_not_given":[]}`
	noNextChild = `{"dataset_id":"` + dataset + `","data":null,
		"skipped":[{"reason":"closed","count":2,"message":"2 are closed."},{"reason":"workflow_not_given","count":1,"message":"1 is on another workflow."}],
		"workflows_not_given":[{"id":"` + user + `","name":"Issues"},{"id":"` + secondWorkflow + `","name":"Design"}]}`
	noNextChildText = "No child can be taken now.\nSkipped: 2 are closed.\nSkipped: 1 is on another workflow.\n" +
		"No statuses given for: Issues (" + user + "), Design (" + secondWorkflow + ")."
)

// findRequest checks a find, which is a read: a key would mark it as a write.
func findRequest(t *testing.T, r *http.Request, want string) {
	t.Helper()
	if r.Header.Get("Content-Type") != "application/json" || r.Header.Get("Idempotency-Key") != "" {
		t.Errorf("expected JSON without a key: %v", r.Header)
	}
	var expected, got any
	if err := json.Unmarshal([]byte(want), &expected); err != nil {
		t.Error(err)
	}
	if err := json.NewDecoder(r.Body).Decode(&got); err != nil || !reflect.DeepEqual(expected, got) {
		t.Errorf("want %s, got %v (%v)", want, got, err)
	}
}

func nextRoutes() map[string]http.HandlerFunc {
	return map[string]http.HandlerFunc{
		cardPath:                    reply(detail),
		"/api/v1/workflows":         reply(page(`{"id":"`+user+`","name":"Issues"},{"id":"`+secondWorkflow+`","name":"Design"}`, `null`)),
		"/api/v1/workflows/" + user: reply(workflow),
		"/api/v1/workflows/" + secondWorkflow: reply(`{"dataset_id":"` + dataset + `","data":{"id":"` + secondWorkflow + `","name":"Design",
			"statuses":[{"id":"` + secondReady + `","name":"Ready"},{"id":"` + secondStart + `","name":"Doing"}]}}`),
	}
}

func TestNextChild(t *testing.T) {
	routes := nextRoutes()
	routes["POST "+cardPath+"/next-child"] = func(w http.ResponseWriter, r *http.Request) {
		findRequest(t, r, `{"dataset_id":"`+dataset+`","eligible":[
			{"workflow_id":"`+secondWorkflow+`","status_ids":["`+secondReady+`"],"start_status_id":"`+secondStart+`"},
			{"workflow_id":"`+user+`","status_ids":["`+org+`","`+project+`"]}]}`)
		fmt.Fprint(w, nextChild)
	}
	routes["POST "+cardPath+"/reopen"] = mutation(t, history+`}`, 200, saved)
	s := setup(t, routes)
	args := []string{"card", "next", card, "--status", secondReady, "--status", org, "--status", project, "--status", org, "--start", secondStart}
	got := s.run(0, args...)
	if !strings.HasPrefix(got, "Codaset · Next child: joelmoss/codaset#42\n") || !strings.Contains(got, "Test the printer") || !strings.Contains(got, "\nSkipped: 1 is assigned.") {
		t.Error(got)
	}
	// The text shows all that card view does, so it counts as reading the card.
	s.run(0, "card", "reopen", card)
}

func TestNoNextChild(t *testing.T) {
	routes := nextRoutes()
	var failing, childless atomic.Bool
	routes["POST "+cardPath+"/next-child"] = func(w http.ResponseWriter, r *http.Request) {
		if failing.Load() {
			w.WriteHeader(503)
			return
		}
		if childless.Load() {
			fmt.Fprint(w, `{"dataset_id":"`+dataset+`","data":null,"skipped":[],"workflows_not_given":[]}`)
			return
		}
		fmt.Fprint(w, noNextChild)
	}
	s := setup(t, routes)
	args := []string{"card", "next", card, "--status", org}
	if got := s.run(0, args...); got != "Codaset · "+noNextChildText+"\n" {
		t.Error(got)
	}
	var got, want any
	json.Unmarshal([]byte(strings.Replace(noNextChild, "{", `{"environment":"test",`, 1)), &want)
	if err := json.Unmarshal([]byte(s.run(0, append(args, "--json")...)), &got); err != nil || !reflect.DeepEqual(got, want) {
		t.Errorf("JSON should be the API body in its environment: %v", got)
	}
	childless.Store(true)
	if got := s.run(0, args...); got != "Codaset · This card has no children.\n" {
		t.Error(got)
	}
	failing.Store(true)
	s.run(8, args...)
	if got := s.run(0, "card", "view", card) + s.run(0, "pending", "list"); !strings.Contains(got, "None.") {
		t.Errorf("a find is never pending: %s", got)
	}
}

func TestNextChildRefusesUnclearStatuses(t *testing.T) {
	s := setup(t, nextRoutes()) // Without a route for the find, sending one fails the test.
	s.run(0, "status")
	for _, tc := range []struct {
		want  string
		flags []string
	}{
		{"status UUIDs", []string{"--status", "Ready"}},
		{"No status " + card, []string{"--status", card}},
		{"one --start", []string{"--status", org, "--start", org, "--start", project}},
		{"same workflow", []string{"--status", org, "--start", secondStart}},
		{"required", []string{"--start", org}},
	} {
		for _, command := range [][]string{{"card", "next", card}, {"card", "claim-next", card, org}} {
			if got := s.run(2, append(command, tc.flags...)...); !strings.Contains(got, tc.want) {
				t.Errorf("%v %v: %s", command, tc.flags, got)
			}
		}
	}
}

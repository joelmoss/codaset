package main_test

import (
	"fmt"
	"io"
	"net/http"
	"strings"
	"testing"
)

// Person names are unique: an email for an account, or a handle with its source for an import.
func TestMemberLookupPrefersExactNameThenUniqueLogin(t *testing.T) {
	ids := map[string]string{
		"joel@example.test": "00000000-0000-4000-8000-0000000000a1",
		"joel (GitHub)":     "00000000-0000-4000-8000-0000000000a2",
		"joel (GitHub bot)": "00000000-0000-4000-8000-0000000000a3",
		"joel (Shortcut)":   "00000000-0000-4000-8000-0000000000a4",
		"ada@example.test":  "00000000-0000-4000-8000-0000000000a5",
		"grace (Shortcut)":  "00000000-0000-4000-8000-0000000000a6",
	}
	var rows []string
	for name, id := range ids {
		rows = append(rows, `{"id":"`+id+`","name":"`+name+`"}`)
	}
	assigned := make(chan string, 1)
	s := setup(t, map[string]http.HandlerFunc{
		cardPath: reply(detail),
		"/api/v1/organisations/" + org + "/members": reply(page(strings.Join(rows, ","), `null`)),
		"POST " + cardPath + "/assign": func(w http.ResponseWriter, r *http.Request) {
			body, _ := io.ReadAll(r.Body)
			assigned <- string(body)
			fmt.Fprint(w, saved)
		},
	})
	s.run(0, "card", "view", card)
	for value, name := range map[string]string{
		"joel (GitHub)": "joel (GitHub)", "JOEL (shortcut)": "joel (Shortcut)", "joel@example.test": "joel@example.test",
		"ada": "ada@example.test", "Grace": "grace (Shortcut)",
	} {
		s.run(0, "card", "assign", card, value)
		if got := <-assigned; !strings.Contains(got, `"assignee_id":"`+ids[name]+`"`) {
			t.Errorf("%s: %s", value, got)
		}
	}
	got := s.run(2, "card", "assign", card, "joel", "--json")
	for name, id := range ids {
		if strings.HasPrefix(name, "joel") != (strings.Contains(got, name) && strings.Contains(got, id)) {
			t.Errorf("ambiguous refusal must list exactly the four joels: %s", got)
		}
	}
	s.run(4, "card", "assign", card, "nobody")
	if help := s.run(0, "card", "assign", "--help"); !strings.Contains(help, "member email, login, UUID or me") {
		t.Error(help)
	}
}

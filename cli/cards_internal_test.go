package main

import (
	"encoding/json"
	"net/url"
	"strings"
	"testing"

	"github.com/joelmoss/codaset/cli/internal/api"
)

// An explicit repository is a project scope, so it cannot be widened silently.
func TestExplicitRepositoryConflictsWithWiderScope(t *testing.T) {
	repo := api.Repo(t.Context(), "joelmoss/codaset")
	for _, f := range []cardFilters{{Org: "Develop with Style"}, {AllProjects: true}} {
		err := f.apply(t.Context(), nil, url.Values{}, repo)
		if failure, ok := err.(*api.Error); !ok || failure.Exit != 2 || !strings.Contains(failure.Message, "repo") {
			t.Errorf("%+v: %v", f, err)
		}
	}
}

// An agent choosing work from a text list must see what it cannot start.
func TestSummaryMarksABlockedCard(t *testing.T) {
	card := api.Record{"id": "1", "title": "Form", "status": "To do", "open_blocker_count": json.Number("2")}
	if text := summary(card); !strings.HasSuffix(text, "To do  ·  blocked by 2") {
		t.Error(text)
	}
	card["open_blocker_count"] = json.Number("0")
	if text := summary(card); strings.Contains(text, "blocked") {
		t.Error(text)
	}
}

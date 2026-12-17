package main

import (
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

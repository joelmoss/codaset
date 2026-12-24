package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/url"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/joelmoss/codaset/cli/internal/api"
	"github.com/spf13/cobra"
)

func pagination(cmd *cobra.Command, p *api.Pagination) {
	f := cmd.Flags()
	f.IntVar(&p.Limit, "limit", 25, "Page size (1–100)")
	f.StringVar(&p.Cursor, "cursor", "", "Continue from this opaque cursor")
	f.BoolVar(&p.All, "paginate", false, "Fetch all remaining pages")
	cmd.PreRunE = func(*cobra.Command, []string) error {
		if p.Limit < 1 || p.Limit > 100 {
			return api.Invalid("Use --limit between 1 and 100.")
		}
		if p.Limit == 25 && !f.Changed("limit") {
			p.Limit = 0
		}
		return nil
	}
}

func (a *app) page(title string, page api.Page, format func(api.Record) string) error {
	r := a.result(page.Data)
	r.NextCursor = &page.NextCursor
	return a.print(r, pageText(title, page, format))
}

func pageText(title string, page api.Page, format func(api.Record) string) string {
	var b strings.Builder
	b.WriteString(title)
	for _, row := range page.Data {
		fmt.Fprint(&b, "\n", format(row))
	}
	if len(page.Data) == 0 {
		b.WriteString("\nNo results.")
	}
	if page.NextCursor != nil {
		fmt.Fprint(&b, "\nNext cursor: ", *page.NextCursor)
	}
	return b.String()
}

// cardName is empty for a card with neither a number nor a reference.
func cardName(card api.Record) string {
	if number := card.String("number"); number != "" {
		return number
	}
	return card.String("reference")
}

func summary(row api.Record) string {
	ref := cardName(row)
	if ref == "" {
		ref = row.String("id")
	}
	if reference := row.String("reference"); reference != "" && reference != ref {
		ref += "  (" + reference + ")"
	}
	project := row.String("project")
	if project == "" {
		project = "No project"
	}
	state := row.String("status")
	if row["closed"] == true {
		state += " (closed)"
	}
	if open := count(row, "open_blocker_count"); open != "" {
		state += "  ·  blocked by " + open
	}
	return fmt.Sprintf("%s  %s  ·  %s / %s  ·  %s", ref, row.String("title"), row.String("organisation"), project, state)
}

// parentName is empty for a card without a parent.
func parentName(card api.Record) string {
	id := card.String("parent_id")
	if id == "" {
		return ""
	}
	name := card.String("parent") + " (" + id + ")"
	if number := card.String("parent_number"); number != "" {
		name = number + " " + name
	}
	return name
}

// count is empty for none, and for a summary, which leaves most counts out.
func count(card api.Record, key string) string {
	n, _ := card[key].(json.Number)
	if n == "0" {
		return ""
	}
	return n.String()
}

func progress(card api.Record) string {
	total := count(card, "child_count")
	if total == "" {
		return ""
	}
	return fmt.Sprintf("%v of %s closed", card["closed_child_count"], total)
}

func blockers(card api.Record) string {
	total := count(card, "blocker_count")
	if total == "" {
		return ""
	}
	return fmt.Sprintf("%v open of %s", card["open_blocker_count"], total)
}

func blockedCount(card api.Record) string { return count(card, "blocked_card_count") }

func relatedCount(card api.Record) string { return count(card, "related_count") }

func cardCount(total string) string {
	switch total {
	case "":
		return ""
	case "1":
		return "1 card"
	default:
		return total + " cards"
	}
}

// Only the title is visible in every summary. A JSON reader gets every returned
// field, but a human-readable list must not refresh unseen edit preconditions.
func (a *app) rememberSummary(card api.Record, shown ...string) error {
	if a.json {
		return a.client.RememberCard(card, "title", "description", "type", "assignee_id", "parent_id", "history_seq")
	}
	return a.client.RememberCard(card, append(shown, "title")...)
}

func (a *app) cardPage(title string, page api.Page, shown ...string) error {
	if err := a.page(title, page, summary); err != nil || !a.observing() {
		return err
	}
	for _, card := range page.Data {
		if err := a.remember(a.rememberSummary(card, shown...)); err != nil || a.cacheLost {
			return err
		}
	}
	return nil
}

// linked lists the cards linked to a card, below a heading with their total. A text reader has
// seen the shown fields of each one from the heading and the command.
func (a *app) linked(section, short, title string, total func(api.Record) string, shown ...string) *cobra.Command {
	var p api.Pagination
	cmd := a.command(section+" <ref>", short, cobra.ExactArgs(1), func(ctx context.Context, args []string) error {
		id, err := a.client.Resolve(ctx, args[0], api.Repo(ctx, ""))
		if err != nil {
			return err
		}
		heading := title
		if !a.json {
			// A page cannot give the total over every page. Only the card has it.
			card, err := a.client.Detail(ctx, "cards", id)
			if err != nil {
				return err
			}
			if all := total(card); all != "" {
				heading += " · " + all
			}
		}
		page, err := a.client.Linked(ctx, id, section, p)
		if err != nil {
			return err
		}
		return a.cardPage(heading, page, shown...)
	})
	cmd.Example = "  codaset card " + section + " CODA-12\n  codaset card " + section + " owner/repo#42\n  codaset card " + section + " sc-1042"
	pagination(cmd, &p)
	return cmd
}

func (a *app) cards(use, short string) *cobra.Command {
	var p api.Pagination
	var cmd *cobra.Command
	args := cobra.NoArgs
	if strings.HasPrefix(use, "search") {
		args = cobra.ExactArgs(1)
	}
	cmd = a.command(use, short, args, func(ctx context.Context, args []string) error {
		q := url.Values{}
		if use == "codaset" {
			q.Set("view", "assigned")
		} else {
			if len(args) > 0 {
				q.Set("search", args[0])
			}
			if err := a.filters(ctx, cmd, q); err != nil {
				return err
			}
		}
		page, err := a.client.Cards(ctx, q, p)
		if err != nil {
			return err
		}
		return a.cardPage("Cards", page)
	})
	pagination(cmd, &p)
	if use != "codaset" {
		f := cmd.Flags()
		f.String("org", "", "Organisation name or UUID")
		f.String("project", "", "Project name or UUID")
		f.Bool("all-projects", false, "Ignore the repository")
		f.Bool("no-project", false, "Only cards without a project")
		cmd.MarkFlagsMutuallyExclusive("project", "all-projects", "no-project")
		if use == "list" {
			f.String("view", "", strings.Join(views, ", "))
			cmd.Args = func(cmd *cobra.Command, args []string) error {
				if view, _ := f.GetString("view"); view != "" && !slices.Contains(views, view) {
					return api.Invalid("Unknown view. Choose " + strings.Join(views, ", ") + ".")
				}
				return cobra.NoArgs(cmd, args)
			}
		}
		f.String("assignee", "", "User UUID or me")
		f.Bool("unassigned", false, "Only unassigned cards")
		cmd.MarkFlagsMutuallyExclusive("assignee", "unassigned")
		f.String("creator", "", "User UUID or me")
		f.String("workflow", "", "Workflow name or UUID")
		f.String("status", "", "Status UUID")
		f.String("category", "", "Status category")
		f.String("type", "", "Card type")
		f.Bool("closed", false, "Only closed cards (use --closed=false for open)")
		f.Bool("blocked", false, "Only cards waiting for an open card (use --blocked=false for the others)")
		f.Bool("hide-children", false, "Leave out cards that have a parent")
		f.String("active-since", "", "Only cards with activity since this RFC 3339 time")
	}
	return cmd
}

var views = []string{"assigned", "created", "open", "triage", "waiting", "ready", "in-progress", "recent", "closed"}

func (a *app) filters(ctx context.Context, cmd *cobra.Command, q url.Values) error {
	f := cmd.Flags()
	value := func(name string) string { v, _ := f.GetString(name); return v }
	on := func(name string) bool { v, _ := f.GetBool(name); return v }
	filters := cardFilters{
		Org: value("org"), Project: value("project"), NoProject: on("no-project"), AllProjects: on("all-projects"),
		Workflow: value("workflow"), Status: value("status"), Category: value("category"), Type: value("type"),
		Assignee: value("assignee"), Unassigned: on("unassigned"), Creator: value("creator"),
		HideChildren: on("hide-children"),
	}
	if f.Changed("closed") {
		closed := on("closed")
		filters.Closed = &closed
	}
	if f.Changed("blocked") {
		blocked := on("blocked")
		filters.Blocked = &blocked
	}
	if since := value("active-since"); since != "" {
		if _, err := time.Parse(time.RFC3339, since); err != nil {
			return api.Invalid("Use an RFC 3339 timestamp for --active-since, such as 2026-05-01T00:00:00Z.")
		}
		filters.ActiveSince = since
	}
	if view := value("view"); view != "" {
		q.Set("view", view)
	}
	var repo api.Repository
	if cmd.Name() == "list" {
		repo = api.Repo(ctx, "")
	}
	return filters.apply(ctx, a.client, q, repo)
}

type cardFilters struct {
	Org          string `json:"org,omitempty" jsonschema:"Organisation name or UUID"`
	Project      string `json:"project,omitempty" jsonschema:"Project name or UUID"`
	NoProject    bool   `json:"no_project,omitempty" jsonschema:"Only cards without a project"`
	AllProjects  bool   `json:"all_projects,omitempty" jsonschema:"Ignore repository context"`
	Workflow     string `json:"workflow,omitempty" jsonschema:"Workflow name or UUID"`
	Status       string `json:"status,omitempty" jsonschema:"Status UUID"`
	Category     string `json:"category,omitempty"`
	Type         string `json:"type,omitempty"`
	Assignee     string `json:"assignee,omitempty" jsonschema:"User UUID or me"`
	Unassigned   bool   `json:"unassigned,omitempty"`
	Creator      string `json:"creator,omitempty" jsonschema:"User UUID or me"`
	Closed       *bool  `json:"closed,omitempty" jsonschema:"True for closed only or false for open only"`
	Blocked      *bool  `json:"blocked,omitempty" jsonschema:"True for cards waiting for an open card, false for the others"`
	HideChildren bool   `json:"hide_children,omitempty" jsonschema:"Leave out cards that have a parent"`
	ActiveSince  string `json:"active_since,omitempty" jsonschema:"RFC 3339 timestamp"`
}

func (f cardFilters) apply(ctx context.Context, c *api.Client, q url.Values, repo api.Repository) error {
	if (f.Project != "" && (f.NoProject || f.AllProjects)) || (f.NoProject && f.AllProjects) {
		return api.Invalid("Choose one of project, no_project or all_projects.")
	}
	if repo.Origin == "explicit" && (f.Org != "" || f.AllProjects) {
		return api.Invalid("Choose repo or org and all_projects: repo already selects a project.")
	}
	if f.Unassigned && f.Assignee != "" {
		return api.Invalid("Choose assignee or unassigned.")
	}
	for key, v := range map[string]string{"assignee_id": f.Assignee, "creator_id": f.Creator, "type": f.Type, "category": f.Category, "status_id": f.Status, "active_since": f.ActiveSince} {
		if v != "" {
			q.Set(key, v)
		}
	}
	if f.Unassigned {
		q.Set("assignee_id", "none")
	}
	if f.Closed != nil {
		q.Set("closed", strconv.FormatBool(*f.Closed))
	}
	if f.Blocked != nil {
		q.Set("blocked", strconv.FormatBool(*f.Blocked))
	}
	if f.HideChildren {
		q.Set("children", "hidden")
	}
	org, err := c.ID(ctx, "organisations", f.Org, "")
	if err != nil {
		return err
	}
	if org != "" {
		q.Set("organisation_id", org)
	}
	// Workflow names repeat across organisations. Look one up in the organisation that the
	// project or repository implies when there is no explicit one.
	scope := org
	named := f.Workflow != "" && !api.IsUUID(f.Workflow)
	var project string
	switch {
	case f.NoProject:
		project = "none"
	case f.Project != "" && (named || !api.IsUUID(f.Project)):
		row, err := c.Lookup(ctx, "projects", f.Project, org)
		if err != nil {
			return err
		}
		project, scope = row.String("id"), row.String("organisation_id")
	case f.Project != "":
		project = f.Project
	case !f.AllProjects && org == "":
		project, scope, err = c.RepoScope(ctx, repo)
		if err != nil {
			return err
		}
	}
	if project != "" {
		q.Set("project_id", project)
	}
	workflow, err := c.ID(ctx, "workflows", f.Workflow, scope)
	if workflow != "" {
		q.Set("workflow_id", workflow)
	}
	return err
}

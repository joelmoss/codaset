package main

import (
	"context"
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

func summary(row api.Record) string {
	ref := row.String("reference")
	if ref == "" {
		ref = row.String("id")
	}
	project := row.String("project")
	if project == "" {
		project = "No project"
	}
	state := row.String("status")
	if row["closed"] == true {
		state += " (closed)"
	}
	return fmt.Sprintf("%s  %s  ·  %s / %s  ·  %s", ref, row.String("title"), row.String("organisation"), project, state)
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
		return a.page("Cards", page, summary)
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
		f.String("active-since", "", "Only cards with activity since this RFC 3339 time")
	}
	return cmd
}

var views = []string{"assigned", "created", "open", "triage", "waiting", "ready", "in-progress", "recent", "closed"}

func (a *app) filters(ctx context.Context, cmd *cobra.Command, q url.Values) error {
	f := cmd.Flags()
	value := func(name string) string { v, _ := f.GetString(name); return v }
	on := func(name string) bool { v, _ := f.GetBool(name); return v }
	for _, key := range []string{"view", "assignee", "creator", "type", "category", "status"} {
		if v := value(key); v != "" {
			if key == "assignee" || key == "creator" || key == "status" {
				key += "_id"
			}
			q.Set(key, v)
		}
	}
	if since := value("active-since"); since != "" {
		if _, err := time.Parse(time.RFC3339, since); err != nil {
			return api.Invalid("Use an RFC 3339 timestamp for --active-since, such as 2026-05-01T00:00:00Z.")
		}
		q.Set("active_since", since)
	}
	if on("unassigned") {
		q.Set("assignee_id", "none")
	}
	if f.Changed("closed") {
		q.Set("closed", strconv.FormatBool(on("closed")))
	}
	org, err := a.client.ID(ctx, "organisations", value("org"), "")
	if err != nil {
		return err
	}
	if org != "" {
		q.Set("organisation_id", org)
	}
	// Workflow names repeat across organisations. Look one up in the organisation that the
	// project or repository implies when there is no explicit one.
	scope := org
	named := value("workflow") != "" && !api.IsUUID(value("workflow"))
	var project string
	switch {
	case on("no-project"):
		project = "none"
	case f.Changed("project") && (named || !api.IsUUID(value("project"))):
		row, err := a.client.Lookup(ctx, "projects", value("project"), org)
		if err != nil {
			return err
		}
		project, scope = row.String("id"), row.String("organisation_id")
	case f.Changed("project"):
		project = value("project")
	case cmd.Name() == "list" && !on("all-projects") && org == "":
		project, scope, err = a.client.RepoScope(ctx, api.Repo(ctx, ""))
		if err != nil {
			return err
		}
	}
	if project != "" {
		q.Set("project_id", project)
	}
	workflow, err := a.client.ID(ctx, "workflows", value("workflow"), scope)
	if workflow != "" {
		q.Set("workflow_id", workflow)
	}
	return err
}

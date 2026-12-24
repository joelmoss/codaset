package main

import (
	"context"
	"fmt"
	"net/url"
	"os/exec"
	"runtime"
	"slices"
	"strings"

	"github.com/joelmoss/codaset/cli/internal/api"
	"github.com/spf13/cobra"
)

func (a *app) inspect(verb, short string) *cobra.Command {
	var p api.Pagination
	var comments, activity, web, source bool
	cmd := a.command(verb+" <ref>", short, cobra.ExactArgs(1), func(ctx context.Context, args []string) error {
		id, err := a.client.Resolve(ctx, args[0], api.Repo(ctx, ""))
		if err != nil {
			return err
		}
		if verb == "comments" || verb == "activity" {
			page, err := a.client.Discussion(ctx, id, verb, p)
			if err != nil {
				return err
			}
			if err := a.page(verb, page, event); err != nil || !a.observing() || verb != "comments" {
				return err
			}
			return a.remember(a.client.RememberComments(page.Data))
		}
		card, err := a.client.Detail(ctx, "cards", id)
		if err != nil {
			return err
		}
		if web || source {
			return a.link(ctx, card, source)
		}
		if verb == "actions" {
			if err := a.print(a.result(card["actions"]), a.actionText(card)); err != nil || !a.observing() {
				return err
			}
			return a.remember(a.client.RememberCard(card, "history_seq"))
		}
		var b strings.Builder
		b.WriteString(a.viewText(card))
		if activity && comments && p.Cursor != "" {
			return api.Invalid("Continue one section at a time with card comments or card activity.")
		}
		for _, section := range []string{"comments", "activity"} {
			if section == "comments" && !comments || section == "activity" && !activity {
				continue
			}
			page, err := a.client.Discussion(ctx, id, section, p)
			if err != nil {
				return err
			}
			card[section] = page
			fmt.Fprintf(&b, "\n%s", pageText(section, page, event))
		}
		if err := a.print(a.result(card), b.String()); err != nil || !a.observing() {
			return err
		}
		if err := a.remember(a.rememberView(card)); err != nil || a.cacheLost {
			return err
		}
		if page, ok := card["comments"].(api.Page); ok {
			return a.remember(a.client.RememberComments(page.Data))
		}
		return nil
	})
	cmd.Example = "  codaset card " + verb + " CODA-12\n  codaset card " + verb + " owner/repo#42\n  codaset card " + verb + " sc-1042"
	if verb != "actions" {
		pagination(cmd, &p)
	}
	if verb == "view" {
		f := cmd.Flags()
		f.BoolVar(&comments, "comments", false, "Include comments")
		f.BoolVar(&activity, "activity", false, "Include activity")
		f.BoolVar(&web, "web", false, "Open Codaset (return URL with --json)")
		f.BoolVar(&source, "source", false, "Open original tracker (return URL with --json)")
		cmd.MarkFlagsMutuallyExclusive("web", "source")
		for _, flag := range []string{"comments", "activity"} {
			cmd.MarkFlagsMutuallyExclusive("web", "source", flag)
		}
	}
	return cmd
}

func (a *app) viewText(card api.Record) string {
	var b strings.Builder
	fmt.Fprintf(&b, "%s\n%s · %s · %v comments\n", summary(card), card.String("workflow"),
		card.String("type"), card["comment_count"])
	if number := card.String("number"); number != "" {
		fmt.Fprintln(&b, "Number:", number)
	}
	assignee := card.Object("assignee").String("name")
	if assignee == "" {
		assignee = "Unassigned"
	}
	fmt.Fprintf(&b, "Assignee: %s · Created by %s on %s\n", assignee,
		card.Object("creator").String("name"), card.String("created_at"))
	if outcome := card.String("outcome"); outcome != "" {
		fmt.Fprintln(&b, "Outcome:", outcome)
	}
	if parent := parentName(card); parent != "" {
		fmt.Fprintln(&b, "Parent:", parent)
	}
	if closed := progress(card); closed != "" {
		fmt.Fprintln(&b, "Children:", closed)
	}
	if open := blockers(card); open != "" {
		fmt.Fprintln(&b, "Blocked by:", open)
	}
	if waiting := cardCount(blockedCount(card)); waiting != "" {
		fmt.Fprintln(&b, "Blocks:", waiting)
	}
	if related := cardCount(relatedCount(card)); related != "" {
		fmt.Fprintln(&b, "Related:", related)
	}
	fmt.Fprintf(&b, "%s\n\n%s\n\n%s", card.String("url"), card.String("description"), a.actionText(card))
	return b.String()
}

// rememberView records the fields that viewText shows.
func (a *app) rememberView(card api.Record) error {
	return a.client.RememberCard(card, "title", "description", "type", "assignee_id", "parent_id", "history_seq")
}

func (a *app) link(ctx context.Context, card api.Record, source bool) error {
	link := card.String("url")
	if source {
		link = card.String("source_url")
	}
	if link == "" {
		return api.Failure(4, "no_source", "This card has no source. Use --web for Codaset.")
	}
	u, err := url.Parse(link)
	if err != nil || u.Hostname() == "" || u.User != nil || (u.Scheme != "https" && u.Scheme != "http") {
		return api.Invalid("Expected an HTTP or HTTPS card link.")
	}
	if !a.json {
		opener := "xdg-open"
		if runtime.GOOS == "darwin" {
			opener = "open"
		}
		if err := exec.CommandContext(ctx, opener, link).Run(); err != nil {
			return api.Failure(1, "browser", "Could not open browser. Visit "+link)
		}
	}
	return a.print(a.result(api.Record{"url": link}), link)
}

// v1 lists no actions without cards:write, which must not read as a card with no legal moves.
func (a *app) actionText(card api.Record) string {
	canWrite := slices.Contains(a.client.Context.Scopes, "cards:write")
	var b strings.Builder
	b.WriteString("Actions:")
	actions := card.Rows("actions")
	switch {
	case len(actions) == 0 && !canWrite:
		b.WriteString(" not listed, because this token lacks the cards:write scope")
	case len(actions) == 0:
		b.WriteString(" none")
	}
	for _, action := range actions {
		fmt.Fprintf(&b, "\n  %s %s", action.String("verb"), action.String("status"))
		switch {
		case action["current"] == true:
			b.WriteString(" (current)")
		case action["allowed"] != true:
			fmt.Fprint(&b, " · blocked: ", action.Object("refusal").String("message"))
		case action["needs_confirmation"] == true:
			b.WriteString(" · needs a person to confirm")
		}
		for _, warning := range action.Rows("warnings") {
			fmt.Fprint(&b, " · warning: ", warning.String("message"))
		}
	}
	return b.String()
}

func event(row api.Record) string {
	if body, ok := row["body"]; ok {
		return fmt.Sprintf("%s  %s  %s\n%v", row.String("created_at"), row.Object("author").String("name"), row.String("id"), body)
	}
	fields := []string{row.String("created_at"), row.Object("actor").String("name")}
	if row["undo"] == true {
		fields = append(fields, "undo")
	}
	for _, key := range []string{"action", "provider", "status", "outcome_name"} {
		if value := row.String(key); value != "" {
			fields = append(fields, value)
		}
	}
	_, from := row["from_project_id"]
	_, to := row["to_project_id"]
	if from || to {
		fields = append(fields, projectName(row, "from")+" → "+projectName(row, "to"))
	}
	if other := row.String("other_card_title"); other != "" {
		if former := row.String("former_parent_title"); former != "" {
			other = former + " → " + other
		}
		fields = append(fields, other)
	}
	return strings.Join(fields, " ")
}

// A relocation's null side is a card without a project, not a missing value.
func projectName(row api.Record, side string) string {
	if row[side+"_project_id"] == nil {
		return "No project"
	}
	if name := row.String(side + "_project_name"); name != "" {
		return name
	}
	return row.String(side + "_project_id")
}

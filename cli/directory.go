package main

import (
	"context"
	"fmt"
	"strings"

	"github.com/joelmoss/codaset/cli/internal/api"
	"github.com/spf13/cobra"
)

func (a *app) directory(name, resource string) *cobra.Command {
	group := &cobra.Command{Use: name, Short: "Browse " + resource}
	var org string
	if name != "org" {
		group.PersistentFlags().StringVar(&org, "org", "", "Organisation name or UUID")
	}
	var p api.Pagination
	list := a.command("list", "List visible "+resource, cobra.NoArgs, func(ctx context.Context, _ []string) error {
		id, err := a.client.ID(ctx, "organisations", org, "")
		if err != nil {
			return err
		}
		page, err := a.client.Directory(ctx, resource, id, p)
		if err != nil {
			return err
		}
		return a.page(resource, page, named)
	})
	pagination(list, &p)
	group.AddCommand(list)
	if name == "member" {
		group.MarkPersistentFlagRequired("org")
		return group
	}
	group.AddCommand(a.command("view <name-or-uuid>", "Show "+name+" details", cobra.ExactArgs(1), func(ctx context.Context, args []string) error {
		orgID, err := a.client.ID(ctx, "organisations", org, "")
		if err != nil {
			return err
		}
		if name == "workflow" {
			id, err := a.client.ID(ctx, resource, args[0], orgID)
			if err != nil {
				return err
			}
			row, err := a.client.Detail(ctx, resource, id)
			if err != nil {
				return err
			}
			if orgID != "" && !strings.EqualFold(row.String("organisation_id"), orgID) {
				return api.Failure(4, "not_found", "No matching workflows in that organisation.")
			}
			return a.print(a.result(row), workflowText(row))
		}
		row, err := a.client.Lookup(ctx, resource, args[0], orgID)
		if err != nil {
			return err
		}
		text := named(row) + "\nDefault workflow: " + row.String("default_workflow_id")
		if name == "project" {
			text += fmt.Sprintf("\nOrganisation: %s\nWorkflows: %v", row.String("organisation_id"), row["workflow_ids"])
		}
		if row["personal"] == true {
			text += "\nPersonal organisation"
		}
		return a.print(a.result(row), text)
	}))
	return group
}

func named(row api.Record) string {
	return row.String("name") + codeSuffix(row) + "  " + row.String("id")
}

// codeSuffix is empty for anything but a project, whose code starts its cards' numbers.
func codeSuffix(row api.Record) string {
	if code := row.String("code"); code != "" {
		return " (" + code + ")"
	}
	return ""
}

func workflowText(row api.Record) string {
	var b strings.Builder
	b.WriteString(named(row))
	fmt.Fprint(&b, "\nMovement: ", row.String("movement"))
	outcomes := map[string]string{}
	b.WriteString("\nOutcomes:")
	for _, outcome := range row.Rows("outcomes") {
		outcomes[outcome.String("id")] = outcome.String("name")
		fmt.Fprintf(&b, "\n  %s · success: %v", named(outcome), outcome["success"])
	}
	b.WriteString("\nStatuses (board order):")
	statuses := row.Rows("statuses")
	labels := map[string]string{}
	for _, status := range statuses {
		labels[status.String("id")] = status.String("label")
	}
	// Staged workflows repeat status names, so rows show the same label as "moves to".
	for _, status := range statuses {
		name := status.String("label")
		if name == "" {
			name = status.String("name")
		}
		fmt.Fprintf(&b, "\n  %s  %s · %s", name, status.String("id"), status.String("category"))
		if status["final"] == true {
			b.WriteString(" · final")
		}
		if id := status.String("closes_with_outcome_id"); id != "" {
			fmt.Fprint(&b, " · closes as ", outcomes[id])
		}
		if ids, ok := status["allowed_destination_ids"].([]any); ok {
			var destinations []string
			for _, id := range ids {
				destinations = append(destinations, labels[fmt.Sprint(id)])
			}
			if len(destinations) == 0 {
				destinations = append(destinations, "none")
			}
			fmt.Fprint(&b, " · moves to: ", strings.Join(destinations, ", "))
		}
		if status["requires_assignee"] == true {
			b.WriteString(" · requires assignee")
		}
		var roles []string
		for _, role := range status.Rows("entry_roles") {
			roles = append(roles, role.String("name"))
		}
		if len(roles) > 0 {
			fmt.Fprint(&b, " · one of: ", strings.Join(roles, ", "))
		}
		if limit := status["card_limit"]; limit != nil {
			mode := "warns"
			if status["card_limit_blocks"] == true {
				mode = "blocks"
			}
			fmt.Fprintf(&b, " · limit %v per project (%s)", limit, mode)
		}
	}
	b.WriteString("\nYour roles:")
	for _, role := range row.Rows("roles") {
		fmt.Fprint(&b, "\n  ", named(role))
	}
	return b.String()
}

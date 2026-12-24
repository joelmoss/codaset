package main

import (
	"context"
	"fmt"
	"slices"
	"strings"

	"github.com/joelmoss/codaset/cli/internal/api"
	"github.com/spf13/cobra"
)

func readyFlags(cmd *cobra.Command, statuses, starts *[]string) {
	f := cmd.Flags()
	f.StringArrayVar(statuses, "status", nil, "UUID of a status whose cards are ready to take (repeatable)")
	f.StringArrayVar(starts, "start", nil, "Also require that you could move the card to this status UUID (one for each workflow)")
	cmd.MarkFlagRequired("status")
}

func (a *app) next() *cobra.Command {
	var statuses, starts []string
	cmd := a.command("next <parent-ref>", "Find the first child that you could take now", cobra.ExactArgs(1), func(ctx context.Context, args []string) error {
		id, err := a.client.Resolve(ctx, args[0], api.Repo(ctx, ""))
		if err != nil {
			return err
		}
		ready, err := eligible(ctx, a.client, id, statuses, starts)
		if err != nil {
			return err
		}
		found, err := a.client.NextChild(ctx, id, ready)
		if err != nil {
			return err
		}
		card := found.Object("data")
		var name, view string
		if card != nil {
			if name = card.String("reference"); name == "" {
				name = card.String("title")
			}
			view = a.viewText(card)
		}
		if err := a.observe(found.String("dataset_id"), func(changed bool) error {
			if changed {
				found["dataset_changed"] = true
			}
			return a.output(found, nextChildText(found, name, view))
		}); err != nil || card == nil || !a.observing() {
			return err
		}
		return a.remember(a.rememberView(card))
	})
	cmd.Example = "  codaset card next owner/repo#42 --status <status-id> --start <status-id>"
	readyFlags(cmd, &statuses, &starts)
	return cmd
}

// nextChildText puts the card found between its name and why the children before it were skipped.
func nextChildText(found api.Record, name, card string) string {
	var b strings.Builder
	if card == "" {
		b.WriteString("No child can be taken now.")
	} else {
		fmt.Fprintf(&b, "Next child: %s\n%s", name, card)
	}
	for _, skipped := range found.Rows("skipped") {
		b.WriteString("\nSkipped: " + skipped.String("message"))
	}
	var workflows []string
	for _, workflow := range found.Rows("workflows_not_given") {
		workflows = append(workflows, workflow.String("name")+" ("+workflow.String("id")+")")
	}
	if len(workflows) > 0 {
		b.WriteString("\nNo statuses given for: " + strings.Join(workflows, ", ") + ".")
	}
	return b.String()
}

// eligible groups status UUIDs by workflow, as the API takes them. It accepts no names: one that
// sounds ready does not say that its cards are.
func eligible(ctx context.Context, c *api.Client, parent string, statuses, starts []string) ([]api.Record, error) {
	workflows := map[string]string{}
	for _, id := range slices.Concat(statuses, starts) {
		if !api.IsUUID(id) {
			return nil, api.Invalid("Use status UUIDs for --status and --start. Read them with codaset workflow view.")
		}
		workflows[strings.ToLower(id)] = ""
	}
	if err := findWorkflows(ctx, c, parent, workflows); err != nil {
		return nil, err
	}
	var entries []api.Record
	byWorkflow := map[string]api.Record{}
	for _, id := range statuses {
		id = strings.ToLower(id)
		workflow := workflows[id]
		if workflow == "" {
			return nil, unknownStatus(id)
		}
		entry := byWorkflow[workflow]
		if entry == nil {
			entry = api.Record{"workflow_id": workflow, "status_ids": []string{}}
			byWorkflow[workflow] = entry
			entries = append(entries, entry)
		}
		if ids := entry["status_ids"].([]string); !slices.Contains(ids, id) {
			entry["status_ids"] = append(ids, id)
		}
	}
	for _, id := range starts {
		id = strings.ToLower(id)
		workflow := workflows[id]
		if workflow == "" {
			return nil, unknownStatus(id)
		}
		entry := byWorkflow[workflow]
		if entry == nil {
			return nil, api.Invalid("Add a --status from the same workflow as --start " + id + ".")
		}
		if entry["start_status_id"] != nil {
			return nil, api.Invalid("Choose one --start for each workflow.")
		}
		entry["start_status_id"] = id
	}
	return entries, nil
}

func unknownStatus(id string) error {
	return api.Invalid("No status " + id + " in the parent's organisation. Read them with codaset workflow view.")
}

// findWorkflows fills in the workflow of each status. Only a workflow's own detail lists its
// statuses, so stop reading them once every status is found.
func findWorkflows(ctx context.Context, c *api.Client, parent string, workflows map[string]string) error {
	card, err := c.Detail(ctx, "cards", parent)
	if err != nil {
		return err
	}
	page, err := c.Directory(ctx, "workflows", card.String("organisation_id"), api.Pagination{Limit: 100, All: true})
	if err != nil {
		return err
	}
	missing := len(workflows)
	for _, row := range page.Data {
		if missing == 0 {
			return nil
		}
		workflow, err := c.Detail(ctx, "workflows", row.String("id"))
		if err != nil {
			return err
		}
		for _, status := range workflow.Rows("statuses") {
			if found, wanted := workflows[status.String("id")]; wanted && found == "" {
				workflows[status.String("id")] = workflow.String("id")
				missing--
			}
		}
	}
	return nil
}

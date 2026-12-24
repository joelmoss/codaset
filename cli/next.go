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
		found, err := nextChild(ctx, a.client, id, ready)
		if err != nil {
			return err
		}
		card := found.Object("data")
		var view string
		if card != nil {
			view = a.viewText(card)
		}
		if err := a.observe(found.String("dataset_id"), func(changed bool) error {
			if changed {
				found["dataset_changed"] = true
			}
			return a.output(found, nextChildText(found, card.String("title"), view))
		}); err != nil || card == nil || !a.observing() {
			return err
		}
		return a.remember(a.rememberView(card))
	})
	cmd.Example = "  codaset card next owner/repo#42 --status <status-id> --start <status-id>"
	readyFlags(cmd, &statuses, &starts)
	return cmd
}

func nextChild(ctx context.Context, c *api.Client, parent string, eligible any) (api.Record, error) {
	found, err := c.NextChild(ctx, parent, eligible)
	if err != nil {
		return nil, err
	}
	data := detailData(c, found["data"])
	data["skipped"], data["workflows_not_given"] = found["skipped"], found["workflows_not_given"]
	return data, nil
}

// nextChildText puts the card found between its name and why the children before it were skipped.
// Its title names a card without a reference.
func nextChildText(found api.Record, title, card string) string {
	var b strings.Builder
	skips := found.Rows("skipped")
	switch {
	case card != "":
		name := found.Object("data").String("reference")
		if name == "" {
			name = title
		}
		fmt.Fprintf(&b, "Next child: %s\n%s", name, card)
	case len(skips) == 0:
		b.WriteString("This card has no children.")
	default:
		b.WriteString("No child can be taken now.")
	}
	for _, skipped := range skips {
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
	ids := slices.Concat(statuses, starts)
	for i, id := range ids {
		if !api.IsUUID(id) {
			return nil, api.Invalid("Use status UUIDs for --status and --start. Read them with codaset workflow view.")
		}
		ids[i] = strings.ToLower(id)
	}
	workflows, err := findWorkflows(ctx, c, parent, ids)
	if err != nil {
		return nil, err
	}
	statuses, starts = ids[:len(statuses)], ids[len(statuses):]
	var entries []api.Record
	byWorkflow := map[string]api.Record{}
	for _, id := range statuses {
		workflow := workflows[id]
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
		entry := byWorkflow[workflows[id]]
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

// findWorkflows returns the workflow of every status, or an error naming one it cannot find. Only a
// workflow's own detail lists its statuses, so it stops reading them once every status is found.
func findWorkflows(ctx context.Context, c *api.Client, parent string, statuses []string) (map[string]string, error) {
	card, err := c.Detail(ctx, "cards", parent)
	if err != nil {
		return nil, err
	}
	page, err := c.Directory(ctx, "workflows", card.String("organisation_id"), api.Pagination{Limit: 100, All: true})
	if err != nil {
		return nil, err
	}
	workflows := map[string]string{}
	unknown := func(id string) bool { return workflows[id] == "" }
	for _, row := range page.Data {
		if !slices.ContainsFunc(statuses, unknown) {
			break
		}
		workflow, err := c.Detail(ctx, "workflows", row.String("id"))
		if err != nil {
			return nil, err
		}
		for _, status := range workflow.Rows("statuses") {
			workflows[status.String("id")] = workflow.String("id")
		}
	}
	if i := slices.IndexFunc(statuses, unknown); i >= 0 {
		return nil, api.Invalid("No status " + statuses[i] + " in the parent's organisation. Read them with codaset workflow view.")
	}
	return workflows, nil
}

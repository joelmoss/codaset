package main

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"

	"github.com/joelmoss/codaset/cli/internal/api"
)

type pageInput struct {
	Limit  int    `json:"limit,omitempty" jsonschema:"Page size (default 10 summaries or 20 comments or events)"`
	Cursor string `json:"cursor,omitempty" jsonschema:"Opaque next_cursor from the same query"`
}

func (p pageInput) pagination(size int) api.Pagination {
	if p.Limit != 0 {
		size = p.Limit
	}
	return api.Pagination{Limit: size, Cursor: p.Cursor}
}

type directoryInput struct {
	pageInput
	Org string `json:"org,omitempty" jsonschema:"Organisation name or UUID"`
}

type membersInput struct {
	pageInput
	Org string `json:"org" jsonschema:"Organisation name or UUID"`
}

type workflowInput struct {
	Org      string `json:"org,omitempty" jsonschema:"Organisation name or UUID to disambiguate workflow names"`
	Workflow string `json:"workflow" jsonschema:"Workflow name or UUID"`
}

func directoryPage(ctx context.Context, c *api.Client, resource, org string, p pageInput) (toolOutput, error) {
	id, err := c.ID(ctx, "organisations", org, "")
	if err != nil {
		return toolOutput{}, err
	}
	page, err := c.Directory(ctx, resource, id, p.pagination(10))
	if err != nil {
		return toolOutput{}, err
	}
	var notices strings.Builder
	for _, row := range page.Data {
		// Leave room for a project's code and the UUID in the 180-character text summary.
		name := fmt.Sprintf("%.*s", 142-len(codeSuffix(row)), row.String("name"))
		workflows, _ := row["workflow_ids"].([]any)
		if name == row.String("name") && len(workflows) <= 10 {
			continue
		}
		row["name"] = name
		if len(workflows) > 10 {
			row["workflow_ids"] = workflows[:10]
		}
		row["truncated"] = true
		row["next"] = directoryNext(resource, id, row.String("id"))
		fmt.Fprintf(&notices, "\nEntry truncated. %s", row.String("next"))
	}
	out := pageOutput(c, "list_"+resource, page, named, 180)
	out.text += notices.String()
	return out, nil
}

// Point to an MCP tool where one returns the entry. Only the CLI returns full
// organisation, project and member entries, or a workflow too large for get_workflow.
func directoryNext(resource, org, id string) string {
	if resource == "workflows" {
		return "Call get_workflow with workflow " + id + ". If that is still truncated, run codaset workflow view " + id + " --json"
	}
	if resource == "members" {
		return "Find " + id + " in the output of codaset member list --org " + org + " --paginate --json"
	}
	command := map[string]string{"organisations": "org", "projects": "project", "workflows": "workflow"}
	return "For the full entry, run codaset " + command[resource] + " view " + id + " --json"
}

func getWorkflow(ctx context.Context, c *api.Client, in workflowInput) (toolOutput, error) {
	org, err := c.ID(ctx, "organisations", in.Org, "")
	if err != nil {
		return toolOutput{}, err
	}
	id, err := c.ID(ctx, "workflows", in.Workflow, org)
	if err != nil {
		return toolOutput{}, err
	}
	row, err := c.Detail(ctx, "workflows", id)
	if err != nil {
		return toolOutput{}, err
	}
	truncated, err := previewWorkflow(row)
	if err != nil {
		return toolOutput{}, err
	}
	data := detailData(c, row)
	next := "For the full workflow, run codaset workflow view " + id + " --json"
	if truncated {
		data["truncated"], data["next"] = true, next
	} else {
		// The fallback expands destination IDs into labels, possibly many times.
		if text := workflowText(row); len(text) <= 4096 {
			return toolOutput{data, "Codaset: " + text}, nil
		}
	}
	text := fmt.Sprintf("Codaset: %.180q · Movement: %s\nWorkflow preview truncated. %s", named(row), row.String("movement"), next)
	return toolOutput{data, text}, nil
}

// v1 has no workflow cursor. Keep whole records in order: clipping entry roles or
// allowed destinations inside a status would change the meaning of its rules.
func previewWorkflow(row api.Record) (bool, error) {
	const budget = 16 * 1024
	full, err := json.Marshal(row)
	if err != nil || len(full) <= budget {
		return false, err
	}
	row["name"] = fmt.Sprintf("%.180s", row.String("name"))
	remaining := budget - 2048 // Reserve space for workflow metadata and escaped name.
	for _, key := range []string{"statuses", "outcomes", "roles"} {
		items, ok := row[key].([]any)
		if !ok {
			continue
		}
		for i, item := range items {
			encoded, err := json.Marshal(item)
			if err != nil {
				return false, err
			}
			if len(encoded)+1 > remaining {
				row[key] = items[:i]
				break
			}
			remaining -= len(encoded) + 1
		}
	}
	return true, nil
}

func detailData(c *api.Client, data any) api.Record {
	return api.Record{"environment": c.Context.Environment, "dataset_id": c.Context.DatasetID, "data": data}
}

func pageData(c *api.Client, tool string, p api.Page) api.Record {
	data := detailData(c, p.Data)
	data["next_cursor"] = p.NextCursor
	data["truncated"] = p.NextCursor != nil
	if p.NextCursor != nil {
		data["next"] = "Call " + tool + " again with the same filters and cursor set to next_cursor."
	}
	return data
}

func pageOutput(c *api.Client, tool string, p api.Page, format func(api.Record) string, size int) toolOutput {
	return pageResult(pageData(c, tool, p), p, format, size)
}

// Each row's text is quoted and bounded; clip marks any row it shortens.
func pageResult(data api.Record, p api.Page, format func(api.Record) string, size int) toolOutput {
	text := fmt.Sprintf("Codaset: %d results · Dataset: %s", len(p.Data), p.DatasetID)
	for _, item := range p.Data {
		if size == 0 { // The formatter quotes and bounds its own output.
			text += "\n" + format(item)
		} else {
			text += "\n" + clip(format(item), size)
		}
	}
	if p.NextCursor != nil {
		text += "\n" + data.String("next") + " Cursor: " + *p.NextCursor
	}
	return toolOutput{data, text}
}

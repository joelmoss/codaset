package main

import (
	"context"
	"fmt"
	"slices"
	"strings"

	"github.com/google/jsonschema-go/jsonschema"
	"github.com/joelmoss/codaset/cli/internal/api"
	"github.com/modelcontextprotocol/go-sdk/mcp"
)

type properties = map[string]*jsonschema.Schema

func objectSchema(fields properties, required ...string) *jsonschema.Schema {
	return &jsonschema.Schema{
		Type: "object", Properties: fields, Required: required,
		AdditionalProperties: &jsonschema.Schema{Not: &jsonschema.Schema{}},
	}
}

func idSchema() *jsonschema.Schema {
	return &jsonschema.Schema{Type: "string", Format: "uuid", Pattern: `^[A-Fa-f0-9]{8}-([A-Fa-f0-9]{4}-){3}[A-Fa-f0-9]{12}$`}
}

func nullableID(description string) *jsonschema.Schema {
	id := idSchema()
	id.Type, id.Types, id.Description = "", []string{"string", "null"}, description
	return id
}

func eligibleSchema() *jsonschema.Schema {
	entry := objectSchema(properties{
		"workflow_id":     idSchema(),
		"status_ids":      listSchema(idSchema(), 100),
		"start_status_id": idSchema(),
	}, "workflow_id", "status_ids")
	list := listSchema(entry, 50)
	list.Description = "The statuses whose cards are ready to take, given once for each workflow. Read them with get_workflow. Set start_status_id to also require that you could move the card there once it is yours."
	return list
}

func listSchema(items *jsonschema.Schema, most int) *jsonschema.Schema {
	least := 1
	return &jsonschema.Schema{Type: "array", Items: items, MinItems: &least, MaxItems: &most}
}

// lowerIDs lowercases every UUID in the eligible statuses, which hold nothing else.
func lowerIDs(eligible any) {
	entries, _ := eligible.([]any)
	for _, item := range entries {
		entry, _ := item.(map[string]any)
		for key, value := range entry {
			switch value := value.(type) {
			case string:
				entry[key] = strings.ToLower(value)
			case []any:
				for i, id := range value {
					value[i] = strings.ToLower(fmt.Sprint(id))
				}
			}
		}
	}
}

func editableFields() properties {
	return properties{
		"title":       {Type: "string"},
		"description": {Types: []string{"string", "null"}},
		"type":        {Type: "string", Enum: []any{"bug", "feature", "chore"}},
	}
}

func historySchema(fields properties, required ...string) *jsonschema.Schema {
	fields["expected_history_seq"] = &jsonschema.Schema{Type: "integer", Minimum: new(float64), Description: "Observed history_seq from get_card."}
	return objectSchema(fields, append(required, "expected_history_seq")...)
}

func (s *mcpServer) registerWrites(scopes []string) {
	comments := slices.Contains(scopes, "comments:write")
	if comments {
		s.writeTool("add_comment", api.AddComment, "Post a Markdown comment. Choose a new idempotency_key for each new comment.", "comments:write",
			objectSchema(properties{"body": {Type: "string"}}, "body"), nil)
		s.writeTool("edit_comment", api.EditComment, "Edit your own comment using its exact original body.", "comments:write",
			objectSchema(properties{"comment_id": idSchema(), "body": {Type: "string"}, "original_body": {Type: "string"}}, "comment_id", "body", "original_body"), nil)
	}
	if !slices.Contains(scopes, "cards:write") {
		return
	}
	create := editableFields()
	create["organisation_id"] = idSchema()
	create["project_id"] = nullableID("Omit or use null for no project.")
	create["workflow_id"] = idSchema()
	create["assignee_id"] = nullableID("Member UUID or null for unassigned.")
	s.writeTool("create_card", api.CreateCard, "Create a card in the specified organisation. Choose a new idempotency_key for each new card.", "cards:write",
		objectSchema(create, "organisation_id", "title", "type"), nil)

	child := editableFields()
	child["project_id"] = nullableID("Omit for the parent's project or use null for no project.")
	child["workflow_id"] = idSchema()
	child["workflow_id"].Description = "Omit for the parent's workflow."
	child["type"].Description = "Omit for the parent's type."
	s.writeTool("create_child", api.CreateChild, "Create an unassigned child of card_id in its organisation.", "cards:write",
		objectSchema(child, "title"), nil)

	edit := func() *jsonschema.Schema {
		fields := objectSchema(editableFields())
		one := 1
		fields.MinProperties = &one
		return fields
	}
	s.writeTool("edit_card", api.EditCard, "Edit fields with the exact originals for each change.", "cards:write",
		objectSchema(properties{"changes": edit(), "originals": edit()}, "changes", "originals"), nil)
	s.writeTool("assign_card", api.AssignCard, "Assign or unassign if the assignee still matches.", "cards:write",
		objectSchema(properties{
			"assignee_id":          nullableID("Member UUID or null to unassign."),
			"original_assignee_id": nullableID("Observed member UUID or null to claim only if unassigned."),
		}, "assignee_id", "original_assignee_id"), nil)
	s.writeTool("set_parent", api.SetParent, "Set, change or remove a parent if the current one still matches.", "cards:write",
		objectSchema(properties{
			"parent_id":          nullableID("New parent UUID or null to remove the parent."),
			"original_parent_id": nullableID("Observed parent_id or null."),
		}, "parent_id", "original_parent_id"), nil)
	reorder := properties{"child_id": idSchema(), "before_id": idSchema(), "after_id": idSchema()}
	reorder["child_id"].Description = "The child to move."
	reorder["before_id"].Description = "The child to place it before."
	reorder["after_id"].Description = "The child to place it after."
	s.writeTool("reorder_child", api.ReorderChild, "Place a child of card_id just before or after another. Supply before_id or after_id, not both.", "cards:write",
		objectSchema(reorder, "child_id"), func(in api.Record) string {
			_, before := in["before_id"]
			_, after := in["after_id"]
			if before == after {
				return "supply exactly one of before_id or after_id."
			}
			return ""
		})
	claim := properties{"child_id": idSchema(), "eligible": eligibleSchema()}
	claim["child_id"].Description = "The child that find_next_child returned."
	s.writeTool("claim_next_child", api.ClaimNextChild, "Assign the card that find_next_child returned to yourself, if it is still the next. It does not start the card: move it afterwards.", "cards:write",
		objectSchema(claim, "child_id", "eligible"), nil)
	for _, change := range []struct{ tool, operation, description, field, other string }{
		{"add_blocker", api.AddBlocker, "Say that blocker_id must be finished before card_id.", "blocker_id", "The card that must be finished first."},
		{"remove_blocker", api.RemoveBlocker, "Say that card_id no longer waits for blocker_id.", "blocker_id", "The card that must be finished first."},
		{"add_related", api.AddRelated, "Link two cards for context. It changes nothing else about them.", "related_id", "The other card."},
		{"remove_related", api.RemoveRelated, "Remove a \"Related to\" link between two cards.", "related_id", "The other card."},
	} {
		link := properties{change.field: idSchema()}
		link[change.field].Description = change.other
		s.writeTool(change.tool, change.operation, change.description, "cards:write", objectSchema(link, change.field), nil)
	}

	// Keep each schema a flat object: some hosts reject top-level oneOf, anyOf or allOf.
	move := historySchema(properties{
		"verb":      {Type: "string", Enum: []any{"move", "advance", "pause", "resume"}},
		"status_id": idSchema(),
	}, "verb")
	s.writeTool("move_card", api.MoveCard, "Advance, pause, resume or move. move requires status_id; pause takes an optional status_id to choose its destination; advance and resume take none.", "cards:write", move, moveRule)
	relocate := historySchema(properties{"project_id": nullableID("Omit to keep the project or use null to remove it."), "status_id": idSchema()})
	s.writeTool("relocate_card", api.RelocateCard, "Change project or select a status in another workflow. Supply project_id, status_id or both.", "cards:write", relocate, func(in api.Record) string {
		_, project := in["project_id"]
		_, status := in["status_id"]
		if !project && !status {
			return "supply project_id or status_id, or both."
		}
		return ""
	})
	closeFields := properties{"outcome_id": idSchema()}
	if comments {
		closeFields["comment"] = &jsonschema.Schema{Type: "string", Description: "Post atomically with closure. Undo keeps this comment."}
	}
	s.writeTool("close_card", api.CloseCard, "Close with an outcome.", "cards:write", historySchema(closeFields, "outcome_id"), nil)
	s.writeTool("reopen_card", api.ReopenCard, "Reopen a closed card.", "cards:write", historySchema(properties{}), nil)
	s.writeTool("undo_card_action", api.UndoCardAction, "Reverse the specific action that returned this token.", "cards:write",
		objectSchema(properties{"undo_token": {Type: "string", Pattern: `\S`}}, "undo_token"), nil)
}

func moveRule(in api.Record) string {
	_, status := in["status_id"]
	switch verb := in.String("verb"); {
	case verb == "move" && !status:
		return "verb move requires status_id."
	case (verb == "advance" || verb == "resume") && status:
		return "verb " + verb + " does not take status_id."
	}
	return ""
}

func (s *mcpServer) writeTool(name, operation, description, scope string, schema *jsonschema.Schema, check func(api.Record) string) {
	schema.Properties["dataset_id"] = idSchema()
	schema.Properties["dataset_id"].Description = "Use the dataset_id from a successful read. After reset, discard old IDs and read again."
	schema.Required = append(schema.Required, "dataset_id")
	schema.Properties["dry_run"] = &jsonschema.Schema{Type: "boolean", Description: "Preview without saving."}
	// A generated key lives only in the reply, so a host timeout after commit could
	// duplicate a new card or comment. Those require a key the caller already holds.
	additive := operation == api.CreateCard || operation == api.CreateChild || operation == api.AddComment
	key := &jsonschema.Schema{Type: "string", Pattern: `^[!-~]{1,128}$`, Description: "Optional. Reuse the returned key only for an identical retry."}
	if additive {
		key.Description = "Required. Choose a new unique key (for example a UUID) for each new request. Reuse it only to retry that identical request."
		schema.Required = append(schema.Required, "idempotency_key")
	}
	schema.Properties["idempotency_key"] = key
	var ids []string
	for field, property := range schema.Properties {
		if property.Format == "uuid" {
			ids = append(ids, field)
		}
	}
	if operation != api.CreateCard {
		schema.Properties["card_id"] = idSchema()
		schema.Properties["card_id"].Description = "Resolved Codaset card UUID from this dataset."
		schema.Required = append(schema.Required, "card_id")
		ids = append(ids, "card_id")
	}
	// Writes carry a key or the observed state they change, or the server refuses a repeat.
	tool := &mcp.Tool{Name: name, Description: description + " Changes Codaset only.", Annotations: &mcp.ToolAnnotations{
		DestructiveHint: hint(!additive), IdempotentHint: true, OpenWorldHint: hint(false),
	}}
	registerTool(s, tool, schema, check, func(ctx context.Context, c *api.Client, in api.Record) (toolOutput, error) {
		// UUIDs are case-insensitive, but dataset checks, paths and idempotency compare exact text.
		for _, field := range ids {
			if id, ok := in[field].(string); ok {
				in[field] = strings.ToLower(id)
			}
		}
		lowerIDs(in["eligible"])
		if !slices.Contains(c.Context.Scopes, scope) {
			return toolOutput{}, api.Failure(5, "insufficient_scope", "Requires "+scope+" scope.")
		}
		if in["comment"] != nil && !slices.Contains(c.Context.Scopes, "comments:write") {
			return toolOutput{}, api.Failure(5, "insufficient_scope", "Closing with a comment requires comments:write scope.")
		}
		if in.String("dataset_id") != c.Context.DatasetID {
			return toolOutput{}, api.Failure(7, "stale_dataset", "The Codaset dataset changed.")
		}
		observed, err := c.ObservedDataset()
		if err != nil {
			return toolOutput{}, err
		}
		if observed != c.Context.DatasetID {
			return toolOutput{}, api.UnobservedDataset("get_context", in.String("idempotency_key"))
		}
		m := api.Mutation{
			Operation: operation, DatasetID: in.String("dataset_id"), CardID: in.String("card_id"),
			CommentID: in.String("comment_id"), Key: in.String("idempotency_key"), DryRun: in["dry_run"] == true, Fields: in,
		}
		for _, key := range []string{"dataset_id", "card_id", "comment_id", "idempotency_key", "dry_run"} {
			delete(in, key)
		}
		switch operation {
		case api.RemoveBlocker:
			m.LinkedID = in.String("blocker_id")
			delete(in, "blocker_id")
		case api.RemoveRelated:
			m.LinkedID = in.String("related_id")
			delete(in, "related_id")
		}
		result, err := c.Mutate(ctx, m)
		if err != nil {
			return toolOutput{}, err
		}
		return mutationOutput(result), nil
	})
}

func mutationOutput(result api.Record) toolOutput {
	row := result.Object("data")
	for _, key := range []string{"title", "description", "body"} {
		boundText(row, key, 0, false)
	}
	if row["truncated"] == true {
		// A continuation must never suggest replaying the mutation.
		switch {
		case result["dry_run"] == true:
			row["next"] = "Preview only. See the submitted text or read unchanged fields from the original record."
		case row["card_id"] != nil:
			row["next"] = "Find this id in list_comments with ref set to card_id. Continue that page with text_offsets set to next_text_offsets."
		default:
			row["next"] = continueCard
		}
	}
	return toolOutput{result, writeText(result, row)}
}

// The text fallback carries what the server generated and leaves out imported text.
func writeText(result, row api.Record) string {
	var b strings.Builder
	fmt.Fprintf(&b, "%s\nID: %s", result.String("confirmation"), row.String("id"))
	// A preview does not reserve the number it shows.
	if number := row.String("number"); number != "" && result["dry_run"] != true {
		b.WriteString(" · Number: " + number)
	}
	fmt.Fprintf(&b, " · Dataset: %s · Key: %s", result.String("dataset_id"), result.String("idempotency_key"))
	if card := row.String("card_id"); card != "" {
		fmt.Fprintf(&b, " · Card: %s", card)
	}
	if seq, ok := row["history_seq"]; ok {
		fmt.Fprintf(&b, " · History: %v", seq)
	}
	if token := result.String("undo_token"); token != "" {
		fmt.Fprintf(&b, "\nUndo token: %s", token)
	}
	for _, kind := range []string{"effects", "warnings"} {
		for _, item := range result.Rows(kind) {
			fmt.Fprintf(&b, "\n%s %s: %s", strings.TrimSuffix(kind, "s"), item.String("code"), clip(item.String("message"), 240))
		}
	}
	if row["truncated"] == true {
		// next refers to structured fields; name a read whose text continues every cut.
		// A read returns the saved record, so a preview keeps the structured wording.
		if result["dry_run"] == true {
			b.WriteString("\nLong text not shown. " + row.String("next"))
		} else if card := row.String("card_id"); card != "" {
			b.WriteString("\nLong text not shown. Read it with list_comments with ref " + card + " and follow its continuations.")
		} else {
			b.WriteString("\nLong text not shown. Read it with get_card with ref " + row.String("id") + " and follow its continuations.")
		}
	}
	return b.String()
}

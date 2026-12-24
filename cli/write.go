package main

import (
	"context"
	"io"
	"maps"
	"os"
	"slices"
	"strings"

	"github.com/joelmoss/codaset/cli/internal/api"
	"github.com/spf13/cobra"
	"github.com/spf13/pflag"
)

type write struct {
	cmd                              *cobra.Command
	org, project, workflow, assignee string
	title, kind, body, file          string
	to, outcome, comment, token, key string
	commentCard                      string
	newParent, child, before, after  string
	blocker, related                 string
	statuses, starts                 []string
	dryRun, claim, noProject         bool
}

func (a *app) writes(root, card *cobra.Command) {
	create := a.change(card, "create", "Create a card", api.CreateCard, cobra.NoArgs)
	create.editFlags()
	f := create.cmd.Flags()
	f.StringVar(&create.org, "org", "", "Organisation name or UUID (omit project for no project)")
	f.StringVar(&create.project, "project", "", "Project name or UUID")
	f.StringVar(&create.workflow, "workflow", "", "Workflow name or UUID")
	f.StringVar(&create.assignee, "assignee", "", "Member email, login, UUID or me")
	create.cmd.MarkFlagRequired("title")
	create.cmd.MarkFlagRequired("type")

	child := a.change(card, "create-child <parent-ref>", "Create an unassigned child of a card", api.CreateChild, cobra.ExactArgs(1))
	child.editFlags()
	f = child.cmd.Flags()
	f.StringVar(&child.project, "project", "", "Project name or UUID (default: the parent's)")
	f.BoolVar(&child.noProject, "no-project", false, "Create it without a project")
	f.StringVar(&child.workflow, "workflow", "", "Workflow name or UUID (default: the parent's)")
	child.cmd.MarkFlagsMutuallyExclusive("project", "no-project")
	child.cmd.Flag("type").Usage += " (default: the parent's)"
	child.cmd.MarkFlagRequired("title")

	edit := a.change(card, "edit <ref>", "Edit a card", api.EditCard, cobra.ExactArgs(1))
	edit.editFlags()
	edit.cmd.MarkFlagsOneRequired("title", "type", "body", "body-file")

	assign := a.change(card, "assign <ref> <member>", "Assign by member email, login, UUID or me", api.AssignCard, cobra.ExactArgs(2))
	assign.cmd.Flags().BoolVar(&assign.claim, "if-unassigned", false, "Claim only if still unassigned")
	a.change(card, "unassign <ref>", "Remove the assignee", api.AssignCard, cobra.ExactArgs(1))

	a.change(card, "set-parent <ref> <parent-ref>", "Set or change the parent", api.SetParent, cobra.ExactArgs(2))
	a.change(card, "remove-parent <ref>", "Remove the parent", api.SetParent, cobra.ExactArgs(1))
	reorder := a.change(card, "reorder-child <parent-ref> <child-ref>", "Place a child before or after another", api.ReorderChild, cobra.ExactArgs(2))
	reorder.cmd.Flags().StringVar(&reorder.before, "before", "", "Place it just before this child")
	reorder.cmd.Flags().StringVar(&reorder.after, "after", "", "Place it just after this child")
	reorder.cmd.MarkFlagsMutuallyExclusive("before", "after")
	reorder.cmd.MarkFlagsOneRequired("before", "after")
	claim := a.change(card, "claim-next <parent-ref> <child-ref>", "Assign the next child to yourself, without starting it", api.ClaimNextChild, cobra.ExactArgs(2))
	readyFlags(claim.cmd, &claim.statuses, &claim.starts)
	a.change(card, "add-blocker <ref> <blocker-ref>", "Say that another card must be finished before a card", api.AddBlocker, cobra.ExactArgs(2))
	a.change(card, "remove-blocker <ref> <blocker-ref>", "Say that a card no longer waits for another", api.RemoveBlocker, cobra.ExactArgs(2))
	a.change(card, "add-related <ref> <related-ref>", "Link two cards for context", api.AddRelated, cobra.ExactArgs(2))
	a.change(card, "remove-related <ref> <related-ref>", "Remove a \"Related to\" link between two cards", api.RemoveRelated, cobra.ExactArgs(2))

	a.change(card, "advance <ref>", "Advance to the next step", api.MoveCard, cobra.ExactArgs(1))
	a.change(card, "resume <ref>", "Resume paused work", api.MoveCard, cobra.ExactArgs(1))
	pause := a.change(card, "pause <ref>", "Pause work", api.MoveCard, cobra.ExactArgs(1))
	pause.cmd.Flags().StringVar(&pause.to, "to", "", "Choose a Waiting status by name or UUID")
	move := a.change(card, "move <ref>", "Move to a status", api.MoveCard, cobra.ExactArgs(1))
	move.cmd.Flags().StringVar(&move.to, "to", "", "Destination status name or UUID")
	move.cmd.MarkFlagRequired("to")
	relocate := a.change(card, "relocate <ref>", "Change project or workflow", api.RelocateCard, cobra.ExactArgs(1))
	f = relocate.cmd.Flags()
	f.StringVar(&relocate.project, "project", "", "Project name or UUID")
	f.BoolVar(&relocate.noProject, "no-project", false, "Remove the project")
	f.StringVar(&relocate.workflow, "workflow", "", "Workflow name or UUID")
	f.StringVar(&relocate.to, "to", "", "Status in the destination workflow (name or UUID)")
	relocate.cmd.MarkFlagsMutuallyExclusive("project", "no-project")
	relocate.cmd.MarkFlagsOneRequired("project", "no-project", "workflow")

	closeCard := a.change(card, "close <ref>", "Close with an outcome", api.CloseCard, cobra.ExactArgs(1))
	closeCard.cmd.Flags().StringVar(&closeCard.outcome, "outcome", "", "Outcome name or UUID")
	closeCard.cmd.Flags().StringVar(&closeCard.comment, "comment", "", "Post Markdown atomically with closure (Undo keeps the comment)")
	closeCard.cmd.MarkFlagRequired("outcome")
	a.change(card, "reopen <ref>", "Reopen a card", api.ReopenCard, cobra.ExactArgs(1))
	undo := a.change(card, "undo <ref>", "Reverse a specific action", api.UndoCardAction, cobra.ExactArgs(1))
	undo.cmd.Flags().StringVar(&undo.token, "token", "", "Undo token returned by the action")
	undo.cmd.MarkFlagRequired("token")
	add := a.change(card, "comment <ref>", "Add a comment", api.AddComment, cobra.ExactArgs(1))
	add.bodyFlags()
	add.cmd.MarkFlagsOneRequired("body", "body-file")
	comments := &cobra.Command{Use: "comment", Short: "Manage your Codaset comments"}
	root.AddCommand(comments)
	change := a.change(comments, "edit <comment-id>", "Edit your comment", api.EditComment, cobra.ExactArgs(1))
	change.bodyFlags()
	change.cmd.MarkFlagsOneRequired("body", "body-file")
	remove := a.change(comments, "delete <comment-id>", "Delete your comment", api.DeleteComment, cobra.ExactArgs(1))
	for _, w := range []*write{change, remove} {
		w.cmd.Flags().StringVar(&w.commentCard, "card", "", "The comment's card (default: from card comments)")
	}
}

func (a *app) change(group *cobra.Command, use, short, operation string, args cobra.PositionalArgs) *write {
	w := &write{}
	w.cmd = a.command(use, short+" in Codaset only", args, w.run(a, operation))
	w.cmd.Flags().BoolVar(&w.dryRun, "dry-run", false, "Preview without saving")
	w.cmd.Flags().StringVar(&w.key, "idempotency-key", "", "Unique operation key; reuse only with an identical retry")
	group.AddCommand(w.cmd)
	return w
}

func (w *write) editFlags() {
	f := w.cmd.Flags()
	f.StringVar(&w.title, "title", "", "Card title")
	f.StringVar(&w.kind, "type", "", "bug, feature or chore")
	w.bodyFlags()
}

func (w *write) bodyFlags() {
	f := w.cmd.Flags()
	f.StringVar(&w.body, "body", "", "Markdown body")
	f.StringVar(&w.file, "body-file", "", "Read Markdown from a file or - for stdin")
	w.cmd.MarkFlagsMutuallyExclusive("body", "body-file")
}

func (w *write) run(a *app, operation string) action {
	return func(ctx context.Context, args []string) error {
		if strings.TrimSpace(os.Getenv("CODASET_SESSION")) == "" {
			return api.Failure(2, "missing_session", "Restore CODASET_SESSION for retries. For new work, export CODASET_SESSION=$(codaset session).")
		}
		c := a.client
		dataset, err := c.ObservedDataset()
		if err != nil {
			return err
		}
		if dataset == "" {
			// Only the original session holds the pending request. From a new one, the rebuilt
			// request can differ and apply the change twice.
			e := api.UnobservedDataset("codaset auth status", w.key)
			e.Next = "Run codaset auth status and read the target. To retry a write from an earlier session, " +
				"restore that CODASET_SESSION instead and compare the dataset ID with the original: only that " +
				"session can replay the identical request."
			return e
		}
		if dataset != c.Context.DatasetID {
			return api.Failure(7, "stale_dataset", "Check the current dataset with codaset auth status before writing.")
		}
		if w.cmd.Flags().Changed("body-file") {
			var data []byte
			if w.file == "-" {
				data, err = readStdin(ctx)
			} else {
				data, err = os.ReadFile(w.file)
			}
			if ctx.Err() != nil {
				return ctx.Err()
			}
			if err != nil {
				return api.Invalid("Cannot read --body-file. Check the path or stdin.")
			}
			w.body = string(data)
		}
		m := api.Mutation{Operation: operation, DatasetID: dataset, Fields: api.Record{}, DryRun: w.dryRun, Key: w.key}
		intent := api.Record{"command": w.cmd.CommandPath()}
		w.cmd.LocalNonPersistentFlags().VisitAll(func(f *pflag.Flag) {
			if !f.Changed {
				return
			}
			switch f.Name {
			case "idempotency-key", "dry-run", "card":
			case "body-file", "body":
				intent["body"] = w.body
			default:
				intent[f.Name] = f.Value.String()
			}
		})
		// Resolve only the cards named here. MutateCLI calls the preparation step only when there
		// is no pending request to replay.
		var prepare func(*api.Mutation) error
		switch operation {
		case api.CreateCard:
			if w.org == "" && w.project == "" {
				repo := api.Repo(ctx, "")
				if repo.Name == "" {
					return api.Invalid("Choose --project or --org for a projectless card.")
				}
				intent["repository"] = repo.Name
				w.org, w.project = repo.Organisation, repo.Project
			}
			prepare = func(m *api.Mutation) error { return w.create(ctx, c, m.Fields) }
		case api.EditComment, api.DeleteComment:
			m.CommentID = strings.ToLower(args[0])
			if w.commentCard != "" {
				m.CardID, err = c.Resolve(ctx, w.commentCard, api.Repo(ctx, ""))
			} else if m.CardID, _, err = c.CommentParent(m.CommentID); err == nil && m.CardID == "" {
				// A deleted comment cannot be read again, but --card still finds its pending request.
				return api.Invalid("Pass --card with the comment's card, or read codaset card comments <ref> first.")
			}
			prepare = func(m *api.Mutation) error { return w.changeComment(ctx, c, m) }
		case api.SetParent, api.ReorderChild, api.ClaimNextChild, api.AddBlocker, api.RemoveBlocker, api.AddRelated, api.RemoveRelated:
			switch operation {
			case api.ReorderChild, api.ClaimNextChild:
				w.child = args[1]
			case api.AddBlocker, api.RemoveBlocker:
				w.blocker = args[1]
			case api.AddRelated, api.RemoveRelated:
				w.related = args[1]
			default:
				if len(args) > 1 {
					w.newParent = args[1]
				}
			}
			repo := api.Repo(ctx, "")
			if m.CardID, err = c.Resolve(ctx, args[0], repo); err == nil {
				err = w.resolveOthers(ctx, c, repo, intent)
			}
			prepare = func(m *api.Mutation) error { return w.prepareCard(ctx, c, m) }
		default:
			m.CardID, err = c.Resolve(ctx, args[0], api.Repo(ctx, ""))
			if len(args) > 1 {
				w.assignee = args[1]
				intent["member"] = w.assignee
			}
			prepare = func(m *api.Mutation) error { return w.prepareCard(ctx, c, m) }
		}
		if err != nil {
			return err
		}
		// The journal identity and HTTP path must use the same UUID spelling.
		m.CardID = strings.ToLower(m.CardID)
		return c.MutateCLI(ctx, m, intent, prepare, func(result api.Record) error {
			if err := a.output(result, w.text(operation, result)); err != nil {
				return err
			}
			if !w.dryRun && a.observing() {
				if err := a.rememberSaved(w, operation, result); err != nil && !a.json {
					os.Stderr.WriteString("Saved, but could not remember the result. Read the card again.\n")
				}
			}
			return nil
		})
	}
}

// resolveOthers resolves the cards named besides the target. Like the target's, their UUIDs
// identify a pending request, as #42 names a different card in another repository.
func (w *write) resolveOthers(ctx context.Context, c *api.Client, repo api.Repository, intent api.Record) error {
	for _, card := range []struct {
		name string
		ref  *string
	}{{"parent", &w.newParent}, {"child", &w.child}, {"blocker", &w.blocker}, {"related", &w.related}, {"before", &w.before}, {"after", &w.after}} {
		if *card.ref == "" {
			continue
		}
		id, err := c.Resolve(ctx, *card.ref, repo)
		if err != nil {
			return err
		}
		*card.ref = strings.ToLower(id)
		intent[card.name] = *card.ref
	}
	return nil
}

// readStdin stops waiting when Ctrl-C cancels the command. The reader is left behind, which is
// fine because the process is about to exit.
func readStdin(ctx context.Context) ([]byte, error) {
	type read struct {
		data []byte
		err  error
	}
	done := make(chan read, 1)
	go func() {
		data, err := io.ReadAll(os.Stdin)
		done <- read{data, err}
	}()
	select {
	case r := <-done:
		return r.data, r.err
	case <-ctx.Done():
		return nil, ctx.Err()
	}
}

// rememberSaved records what this write itself set, so the next write needs no extra read.
// Only operations the server checks against expected history (or that start a history) may
// record the new history_seq: an edit or assignment response can include someone else's later
// move or close, which the user never saw.
func (a *app) rememberSaved(w *write, operation string, result api.Record) error {
	data := result.Object("data")
	switch operation {
	case api.AddComment, api.EditComment:
		return a.client.RememberComments([]api.Record{data})
	case api.DeleteComment:
		return nil
	}
	fields := []string{"title"}
	if a.json {
		fields = append(fields, "description", "type", "assignee_id", "parent_id")
	}
	switch operation {
	case api.AssignCard, api.ClaimNextChild:
		fields = append(fields, "assignee_id")
	case api.SetParent:
		fields = append(fields, "parent_id")
	case api.ReorderChild, api.AddBlocker, api.RemoveBlocker, api.AddRelated, api.RemoveRelated:
	case api.UndoCardAction:
		switch undoneLink(result) {
		case "":
			fields = append(fields, "history_seq")
		case "parent_undone":
			fields = append(fields, "parent_id")
		}
	case api.CreateCard, api.CreateChild:
		fields = append(fields, "assignee_id", "parent_id", "history_seq")
		fallthrough
	case api.EditCard:
		// Record the server's values for the editable fields the caller supplied.
		supplied := api.Record{}
		w.editFields(supplied)
		for field := range supplied {
			fields = append(fields, field)
		}
	default:
		fields = append(fields, "history_seq")
	}
	return a.client.RememberCard(data, fields...)
}

// undoneLink is the effect of an Undo of a link between cards, which the server does not check
// against expected history. It is empty for any other change.
func undoneLink(result api.Record) string {
	for _, effect := range result.Rows("effects") {
		if code := effect.String("code"); slices.Contains([]string{"parent_undone", "blocker_undone", "related_undone"}, code) {
			return code
		}
	}
	return ""
}

func (w *write) text(operation string, result api.Record) string {
	data := result.Object("data")
	text := strings.TrimPrefix(w.cmd.CommandPath(), "codaset ")
	switch {
	case w.dryRun:
		text += " · preview, nothing saved"
	case result["replayed"] == true:
		text += " · saved (replayed an unconfirmed earlier request; nothing new if that had already applied)"
	default:
		text += " · saved"
	}
	if strings.HasSuffix(operation, "Comment") {
		return text + "\n" + event(data)
	}
	shown := data
	if w.dryRun && (operation == api.CreateCard || operation == api.CreateChild || operation == api.RelocateCard) {
		// A preview does not reserve the new number it shows.
		shown = maps.Clone(data)
		delete(shown, "number")
	}
	text += "\n" + summary(shown)
	if w.dryRun && (operation == api.EditCard || operation == api.CreateCard || operation == api.CreateChild) {
		text += "\n" + data.String("type") + "\n" + data.String("description")
	}
	if workflow := data.String("workflow"); workflow != "" {
		text += "\nWorkflow: " + workflow
	}
	if outcome := data.String("outcome"); outcome != "" {
		text += "\nOutcome: " + outcome
	}
	if w.comment != "" {
		text += "\nComment: " + w.comment
	}
	undone := undoneLink(result)
	if operation == api.SetParent || operation == api.CreateChild || undone == "parent_undone" {
		parent := parentName(data)
		if parent == "" {
			parent = "none"
		}
		text += "\nParent: " + parent
	}
	open := blockers(data)
	switch {
	case operation == api.AddBlocker || operation == api.RemoveBlocker || undone == "blocker_undone":
		if open == "" {
			open = "none"
		}
		text += "\nBlocked by: " + open
	case operation == api.UndoCardAction && undone == "" && open != "":
		text += "\nBlocked by: " + open
	}
	if operation == api.AddRelated || operation == api.RemoveRelated || undone == "related_undone" {
		related := cardCount(relatedCount(data))
		if related == "" {
			related = "none"
		}
		text += "\nRelated: " + related
	}
	if operation == api.AssignCard || operation == api.CreateCard || operation == api.CreateChild || operation == api.ClaimNextChild {
		name := data.Object("assignee").String("name")
		if name == "" {
			name = "Unassigned"
		}
		text += "\nAssignee: " + name
	}
	if operation == api.ClaimNextChild && !w.dryRun {
		// A repeat after a lost reply answers what the claim did, which may no longer be so.
		text += "\nClaimed for you, not started. Check it is still yours with codaset card view, then start it with codaset card move."
	}
	for _, effect := range result.Rows("effects") {
		text += "\n" + effect.String("message")
	}
	for _, warning := range result.Rows("warnings") {
		text += "\nWarning: " + warning.String("message")
	}
	if token := result.String("undo_token"); token != "" {
		text += "\nUndo token: " + token
	}
	return text
}

func (w *write) prepareCard(ctx context.Context, c *api.Client, m *api.Mutation) error {
	switch m.Operation {
	case api.AddComment:
		m.Fields["body"] = w.body
		return nil
	case api.UndoCardAction:
		m.Fields["undo_token"] = w.token
		return nil
	case api.ReorderChild:
		m.Fields["child_id"] = w.child
		if w.before != "" {
			m.Fields["before_id"] = w.before
		} else {
			m.Fields["after_id"] = w.after
		}
		return nil
	case api.ClaimNextChild:
		ready, err := eligible(ctx, c, m.CardID, w.statuses, w.starts)
		if err != nil {
			return err
		}
		m.Fields["child_id"], m.Fields["eligible"] = w.child, ready
		return nil
	case api.AddBlocker:
		m.Fields["blocker_id"] = w.blocker
		return nil
	case api.RemoveBlocker:
		m.LinkedID = w.blocker
		return nil
	case api.AddRelated:
		m.Fields["related_id"] = w.related
		return nil
	case api.RemoveRelated:
		m.LinkedID = w.related
		return nil
	}
	card, err := c.Detail(ctx, "cards", m.CardID)
	if err != nil {
		return err
	}
	switch m.Operation {
	case api.EditCard:
		return w.edit(c, card, m.Fields)
	case api.CreateChild:
		return w.createChild(ctx, c, card.String("organisation_id"), m.Fields)
	case api.SetParent:
		original, ok := card["parent_id"]
		if !ok {
			return api.Failure(1, "invalid_response", "Missing original parent.")
		}
		if err := c.CheckOriginal(card, "parent_id"); err != nil {
			return err
		}
		m.Fields["original_parent_id"], m.Fields["parent_id"] = original, nil
		if w.newParent != "" {
			m.Fields["parent_id"] = w.newParent
		}
		return nil
	case api.AssignCard:
		original, ok := card["assignee_id"]
		if !ok {
			return api.Failure(1, "invalid_response", "Missing original assignee.")
		}
		if w.claim {
			original = nil
		} else if err := c.CheckOriginal(card, "assignee_id"); err != nil {
			return err
		}
		m.Fields["original_assignee_id"], m.Fields["assignee_id"] = original, nil
		if w.assignee != "" {
			id, err := member(ctx, c, w.assignee, card.String("organisation_id"))
			if err != nil {
				return err
			}
			m.Fields["assignee_id"] = id
		}
		return nil
	}
	if card["history_seq"] == nil {
		return api.Failure(1, "invalid_response", "Missing card history number.")
	}
	if err := c.CheckOriginal(card, "history_seq"); err != nil {
		return err
	}
	m.Fields["expected_history_seq"] = card["history_seq"]
	switch m.Operation {
	case api.MoveCard:
		return w.move(ctx, c, card, m.Fields)
	case api.RelocateCard:
		return w.relocate(ctx, c, card.String("organisation_id"), m.Fields)
	case api.CloseCard:
		outcome, err := workflowChoice(ctx, c, card.String("workflow_id"), "outcomes", w.outcome, "--outcome")
		if err != nil {
			return err
		}
		m.Fields["outcome_id"] = outcome
		if w.cmd.Flags().Changed("comment") {
			m.Fields["comment"] = w.comment
		}
	}
	return nil
}

func (w *write) changeComment(ctx context.Context, c *api.Client, m *api.Mutation) error {
	row, err := c.OriginalComment(ctx, m.CardID, m.CommentID)
	if err != nil {
		return err
	}
	m.Fields["original_body"] = row.String("body")
	if m.Operation == api.EditComment {
		m.Fields["body"] = w.body
	}
	return nil
}

func (w *write) edit(c *api.Client, card, fields api.Record) error {
	changes, originals := api.Record{}, api.Record{}
	w.editFields(changes)
	for key := range changes {
		value, ok := card[key]
		if !ok {
			return api.Failure(1, "invalid_response", "Missing original "+key+".")
		}
		if err := c.CheckOriginal(card, key); err != nil {
			return err
		}
		originals[key] = value
	}
	fields["changes"], fields["originals"] = changes, originals
	return nil
}

// projectField leaves the project out when no flag names one, so the server chooses it.
func (w *write) projectField(ctx context.Context, c *api.Client, org string, fields api.Record) error {
	if w.noProject {
		fields["project_id"] = nil
	} else if w.project != "" {
		id, err := c.ID(ctx, "projects", w.project, org)
		if err != nil {
			return err
		}
		fields["project_id"] = id
	}
	return nil
}

func (w *write) createChild(ctx context.Context, c *api.Client, org string, fields api.Record) error {
	w.editFields(fields)
	if err := w.projectField(ctx, c, org, fields); err != nil {
		return err
	}
	if w.workflow != "" {
		id, err := c.ID(ctx, "workflows", w.workflow, org)
		if err != nil {
			return err
		}
		fields["workflow_id"] = id
	}
	return nil
}

func (w *write) relocate(ctx context.Context, c *api.Client, org string, fields api.Record) error {
	if err := w.projectField(ctx, c, org, fields); err != nil {
		return err
	}
	if w.workflow == "" {
		if w.to != "" || (!w.noProject && w.project == "") {
			return api.Invalid("Specify --workflow to select a destination status.")
		}
		return nil
	}
	id, err := c.ID(ctx, "workflows", w.workflow, org)
	if err != nil {
		return err
	}
	status, err := workflowChoice(ctx, c, id, "statuses", w.to, "--to")
	if err != nil {
		return err
	}
	fields["status_id"] = status
	return nil
}

func workflowChoice(ctx context.Context, c *api.Client, id, section, value, flag string) (string, error) {
	workflow, err := c.Detail(ctx, "workflows", id)
	if err != nil {
		return "", err
	}
	row, err := api.Match(workflow.Rows(section), value, flag)
	return row.String("id"), err
}

func (w *write) move(ctx context.Context, c *api.Client, card, fields api.Record) error {
	verb := w.cmd.Name()
	fields["verb"] = verb
	if verb == "advance" || verb == "resume" {
		return nil
	}
	var choices []api.Record
	for _, action := range card.Rows("actions") {
		if action.String("verb") == verb {
			choices = append(choices, api.Record{"id": action["status_id"], "label": action["status"]})
		}
	}
	if w.to == "" && len(choices) <= 1 {
		return nil
	}
	// Actions carry stage-qualified labels. Join raw names by ID without
	// broadening the set of destinations offered for this verb.
	if w.to != "" && !api.IsUUID(w.to) {
		workflow, err := c.Detail(ctx, "workflows", card.String("workflow_id"))
		if err != nil {
			return err
		}
		names := map[string]string{}
		for _, status := range workflow.Rows("statuses") {
			names[status.String("id")] = status.String("name")
		}
		for _, choice := range choices {
			choice["name"] = names[choice.String("id")]
		}
	}
	row, err := api.Match(choices, w.to, "--to")
	if err != nil {
		return err
	}
	fields["status_id"] = row.String("id")
	return nil
}

func (w *write) editFields(fields api.Record) {
	flags := w.cmd.Flags()
	if flags.Changed("title") {
		fields["title"] = w.title
	}
	if flags.Changed("type") {
		fields["type"] = w.kind
	}
	if flags.Changed("body") || flags.Changed("body-file") {
		fields["description"] = w.body
	}
}

func (w *write) create(ctx context.Context, c *api.Client, fields api.Record) error {
	org, err := c.ID(ctx, "organisations", w.org, "")
	if err != nil {
		return err
	}
	if w.project != "" {
		project, err := c.Lookup(ctx, "projects", w.project, org)
		if err != nil {
			return err
		}
		org = project.String("organisation_id")
		fields["project_id"] = project.String("id")
	}
	fields["organisation_id"] = org
	w.editFields(fields)
	if w.workflow != "" {
		id, err := c.ID(ctx, "workflows", w.workflow, org)
		if err != nil {
			return err
		}
		fields["workflow_id"] = id
	}
	if w.assignee != "" {
		id, err := member(ctx, c, w.assignee, org)
		if err != nil {
			return err
		}
		fields["assignee_id"] = id
	}
	return nil
}

func member(ctx context.Context, c *api.Client, value, org string) (string, error) {
	if value == "me" {
		return c.Context.User.ID, nil
	}
	return c.ID(ctx, "members", value, org)
}

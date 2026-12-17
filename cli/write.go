package main

import (
	"context"
	"io"
	"os"
	"strings"

	"github.com/joelmoss/codaset/cli/internal/api"
	"github.com/spf13/cobra"
	"github.com/spf13/pflag"
)

type write struct {
	cmd             *cobra.Command
	body, file, key string
	dryRun          bool
}

func (a *app) writes(root, card *cobra.Command) {
	add := a.change(card, "comment <ref>", "Add a comment", api.AddComment, cobra.ExactArgs(1))
	add.bodyFlags()
	add.cmd.MarkFlagsOneRequired("body", "body-file")
}

func (a *app) change(group *cobra.Command, use, short, operation string, args cobra.PositionalArgs) *write {
	w := &write{}
	w.cmd = a.command(use, short+" in Codaset only", args, w.run(a, operation))
	w.cmd.Flags().BoolVar(&w.dryRun, "dry-run", false, "Preview without saving")
	w.cmd.Flags().StringVar(&w.key, "idempotency-key", "", "Unique operation key; reuse only with an identical retry")
	group.AddCommand(w.cmd)
	return w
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
			return api.Failure(7, "missing_session", "Restore CODASET_SESSION for retries. For new work, export CODASET_SESSION=$(codaset session).")
		}
		c := a.client
		dataset, err := c.ObservedDataset()
		if err != nil {
			return err
		}
		if dataset == "" {
			return api.UnobservedDataset("codaset auth status", w.key)
		}
		if dataset != c.Context.DatasetID {
			return api.Failure(7, "stale_dataset", "Check the current dataset with codaset auth status before writing.")
		}
		if w.cmd.Flags().Changed("body-file") {
			var data []byte
			if w.file == "-" {
				data, err = io.ReadAll(os.Stdin)
			} else {
				data, err = os.ReadFile(w.file)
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
			case "idempotency-key", "dry-run":
			case "body-file", "body":
				intent["body"] = w.body
			default:
				intent[f.Name] = f.Value.String()
			}
		})
		// Resolve only the target here. MutateCLI calls the corresponding
		// preparation step only when there is no pending request to replay.
		var prepare func(*api.Mutation) error
		m.CardID, err = c.Resolve(ctx, args[0], api.Repo(ctx, ""))
		prepare = func(m *api.Mutation) error { return w.prepareCard(ctx, c, m) }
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
				if err := a.rememberSaved(w, operation, result.Object("data")); err != nil && !a.json {
					os.Stderr.WriteString("Saved, but could not remember the result. Read the card again.\n")
				}
			}
			return nil
		})
	}
}

// rememberSaved records what this write itself set, so the next write needs no extra read.
func (a *app) rememberSaved(w *write, operation string, data api.Record) error {
	return a.client.RememberComments([]api.Record{data})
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
	return text + "\n" + event(data)
}

func (w *write) prepareCard(ctx context.Context, c *api.Client, m *api.Mutation) error {
	m.Fields["body"] = w.body
	return nil
}

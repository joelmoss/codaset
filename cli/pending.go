package main

import (
	"context"
	"fmt"
	"os"
	"strings"
	"time"

	"github.com/joelmoss/codaset/cli/internal/api"
	"github.com/spf13/cobra"
)

// pending manages this session's unconfirmed writes, which a later identical command replays.
func (a *app) pending() *cobra.Command {
	group := &cobra.Command{Use: "pending", Short: "List or discard unconfirmed writes in this session"}
	session := func(fn action) action {
		return func(ctx context.Context, args []string) error {
			if strings.TrimSpace(os.Getenv("CODASET_SESSION")) == "" {
				return api.Invalid("Set CODASET_SESSION to the session that made the write.")
			}
			return fn(ctx, args)
		}
	}
	group.AddCommand(a.command("list", "List writes whose result was never confirmed", cobra.NoArgs, session(func(context.Context, []string) error {
		pending, err := a.client.PendingOperations()
		if err != nil {
			return err
		}
		var b strings.Builder
		b.WriteString("Pending writes")
		for _, p := range pending {
			if p.Unreadable {
				fmt.Fprintf(&b, "\n%s  unreadable  saved %s", p.ID, p.SavedAt.Format(time.RFC3339))
				continue
			}
			target := "new card"
			if p.CardID != "" {
				target = "card " + p.CardID
			}
			if p.CommentID != "" {
				target += " comment " + p.CommentID
			}
			fmt.Fprintf(&b, "\n%s  %s  %s  key %s  saved %s", p.ID, p.Operation, target, p.Key, p.SavedAt.Format(time.RFC3339))
		}
		if len(pending) == 0 {
			b.WriteString("\nNone.")
		} else {
			b.WriteString("\nVerify each card. Repeat the same command to finish a write, or discard it.")
		}
		return a.output(a.result(pending), b.String())
	})))
	group.AddCommand(a.command("discard <key-or-id>", "Forget a pending write after verifying it", cobra.ExactArgs(1), session(func(_ context.Context, args []string) error {
		if err := a.client.DiscardPending(args[0]); err != nil {
			return err
		}
		return a.output(a.result(map[string]string{"discarded": args[0]}), "Discarded pending write "+args[0]+". The next identical command starts a new write.")
	})))
	return group
}

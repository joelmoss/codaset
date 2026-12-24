package main

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"unicode"

	"github.com/joelmoss/codaset/cli/internal/api"
	"github.com/joelmoss/codaset/cli/internal/auth"
	"github.com/spf13/cobra"
)

type app struct {
	json, quiet bool
	client      *api.Client
	// cacheLost is set once a read could not use the dataset cache. Reads still succeed.
	cacheLost bool
}

type result struct {
	DatasetChanged bool       `json:"dataset_changed,omitempty"`
	NextCursor     **string   `json:"next_cursor,omitempty"` // Omitted on details, null on the last page.
	Data           any        `json:"data,omitempty"`
	Environment    string     `json:"environment,omitempty"`
	DatasetID      string     `json:"dataset_id,omitempty"`
	Error          *api.Error `json:"error,omitempty"`
	Candidates     *api.Page  `json:"candidates,omitempty"`
}

func main() {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt)
	code := run(ctx)
	stop()
	os.Exit(code)
}

func run(ctx context.Context) int {
	a := &app{}
	root := a.cards("codaset", "Show my open assignments")
	root.Long = `Manage Codaset cards. With no command, show your open assignments across organisations.

Sign in with "codaset auth login", which keeps the credential in the system keyring.
Scripts can set CODASET_TOKEN instead, which takes precedence over the sign-in.
CODASET_HOST defaults to https://codaset.app; each host has its own sign-in.
Use "codaset status" to check the repository inferred from Git origin.
Name a card by its number (CODA-12), UUID, owner/repo#42, repo#42, sc-1042 or original URL.
Bare numbers require a recognised GitHub Issues repository.

Changes affect Codaset only. Start each independent terminal or agent with:
  export CODASET_SESSION=$(codaset session)
Read first, including after a reset. Preview with --dry-run.
After an uncertain result, verify before retrying. Use the same --idempotency-key
only for the identical request. After reset, discard IDs, Undo tokens and retry keys.`
	root.Version = version
	root.SilenceErrors = true
	root.SilenceUsage = true
	root.AddCommand(mcpCommand(), a.updateCommand())
	root.AddCommand(&cobra.Command{
		Use: "session", Short: "Generate a fresh CODASET_SESSION for one caller", Args: cobra.NoArgs,
		RunE: func(*cobra.Command, []string) error {
			id := rand.Text()
			return a.emit(a.result(id), id)
		},
	})
	root.AddCommand(a.cards("search <text>", "Search open and closed cards across projects"))
	card := &cobra.Command{Use: "card", Short: "Inspect and change Codaset cards"}
	a.writes(root, card)
	card.AddCommand(a.cards("list", "List cards (default: open in the current repository)"))
	card.AddCommand(a.linked("children", "List children in the parent's order, with progress", "Children", progress, "parent_id"),
		a.linked("blockers", "List the cards that must be finished before a card", "Blockers", blockers),
		a.linked("blocked-cards", "List the cards that wait for a card", "Blocked cards", blockedCount),
		a.linked("related", "List the cards linked to a card for context", "Related cards", relatedCount))
	card.AddCommand(a.next(), a.inspect("view", "Show details, description and available actions"),
		a.inspect("actions", "Show actions, destinations, warnings and refusals"),
		a.inspect("comments", "Read discussion"), a.inspect("activity", "Read history"))
	root.AddCommand(card, a.command("status", "Show environment and repository context", cobra.NoArgs, a.status))
	root.PersistentFlags().BoolVar(&a.json, "json", false, "Return structured JSON")
	root.PersistentFlags().BoolVarP(&a.quiet, "quiet", "q", false, "Suppress human success output")
	authCmd := &cobra.Command{Use: "auth", Short: "Sign in and inspect authentication"}
	authCmd.AddCommand(a.command("status", "Show account, scopes and last import", cobra.NoArgs, a.auth),
		&cobra.Command{Use: "login", Short: "Sign in through the browser and keep the credential in the system keyring",
			Args: cobra.NoArgs, RunE: a.login},
		&cobra.Command{Use: "logout", Short: "Revoke the stored sign-in and remove it from the system keyring",
			Args: cobra.NoArgs, RunE: a.logout})
	root.AddCommand(authCmd, a.pending())
	root.AddCommand(a.directory("org", "organisations"), a.directory("project", "projects"),
		a.directory("workflow", "workflows"), a.directory("member", "members"))
	for _, group := range root.Commands() {
		if group.HasSubCommands() && !group.Runnable() {
			group.Args = cobra.NoArgs
			group.RunE = func(cmd *cobra.Command, _ []string) error { return cmd.Help() }
		}
	}
	err := root.ExecuteContext(ctx)
	if err == nil {
		return 0
	}
	var failure *api.Error
	if ctx.Err() != nil {
		failure = api.Interrupted(err)
	} else if !errors.As(err, &failure) {
		failure = api.Invalid(err.Error())
	}
	if a.json || jsonRequested(os.Args[1:]) {
		r := a.result(nil)
		r.Error, r.Candidates = failure, failure.Candidates
		// Agents read stdout; people and logs read stderr.
		json.NewEncoder(os.Stdout).Encode(r)
		json.NewEncoder(os.Stderr).Encode(r)
	} else {
		text := failure.Error()
		if p := failure.Candidates; p != nil {
			for _, row := range p.Data {
				text += "\n" + row.String("id") + "  " + summary(row)
			}
			if p.NextCursor != nil {
				text += "\nMore cards match."
			}
		}
		fmt.Fprintln(os.Stderr, "Codaset:", plain(text))
	}
	return failure.Exit
}

// jsonRequested finds --json when parsing failed before flags were bound.
func jsonRequested(args []string) bool {
	for _, arg := range args {
		if arg == "--" {
			return false
		}
		if arg == "--json" {
			return true
		}
		if value, ok := strings.CutPrefix(arg, "--json="); ok {
			on, err := strconv.ParseBool(value)
			return err == nil && on
		}
	}
	return false
}

type action func(context.Context, []string) error

func (a *app) command(use, short string, args cobra.PositionalArgs, fn action) *cobra.Command {
	cmd := &cobra.Command{Use: use, Short: short, Args: args}
	cmd.RunE = func(cmd *cobra.Command, args []string) error {
		for _, arg := range args {
			if strings.TrimSpace(arg) == "" {
				return api.Invalid("Specify a non-empty argument.")
			}
		}
		if err := checkFlags(cmd); err != nil {
			return err
		}
		c, err := api.Open(cmd.Context(), "cli")
		if err != nil {
			return err
		}
		a.client = c
		return fn(cmd.Context(), args)
	}
	return cmd
}

func checkFlags(cmd *cobra.Command) error {
	for _, name := range []string{"org", "project", "view", "cursor", "assignee", "creator", "workflow", "status", "category", "type", "active-since",
		"title", "to", "outcome", "token", "body-file", "comment", "card", "before", "after", "idempotency-key"} {
		if f := cmd.Flags().Lookup(name); f != nil && f.Changed && strings.TrimSpace(f.Value.String()) == "" {
			return api.Invalid("Specify a value for --" + name + ".")
		}
	}
	return nil
}

func (a *app) result(data any) result {
	r := result{Data: data}
	if a.client != nil {
		r.DatasetID = a.client.Context.DatasetID
		r.Environment = a.client.Context.Environment
	}
	return r
}

func (a *app) observing() bool {
	return (a.json || !a.quiet) && strings.TrimSpace(os.Getenv("CODASET_SESSION")) != ""
}

func (a *app) print(r result, text string) error {
	return a.observe(r.DatasetID, func(changed bool) error {
		r.DatasetChanged = changed
		return a.output(r, text)
	})
}

// observe outputs a read, telling it whether the dataset changed since the last one, and then
// records the dataset.
func (a *app) observe(dataset string, output func(changed bool) error) error {
	if !a.observing() {
		return output(false)
	}
	old, err := a.client.ObservedDataset()
	if err != nil {
		if err := output(false); err != nil {
			return err
		}
		return a.remember(err)
	}
	changed := old != "" && old != dataset
	if err := output(changed); err != nil {
		return err
	}
	if changed && !a.json {
		fmt.Fprintln(os.Stderr, "Codaset dataset changed. Discard old IDs, cursors and Undo tokens.")
	}
	if old != dataset {
		_, err = a.client.RememberRead()
	}
	return a.remember(err)
}

// remember keeps a read successful when its observation cannot be saved. Writes still need
// the observation, so say once why they will be refused.
func (a *app) remember(err error) error {
	if err == nil || a.cacheLost {
		return nil
	}
	a.cacheLost = true
	fmt.Fprintln(os.Stderr, "Codaset: Could not save this read in the user cache directory, so writes will be refused until it is usable.")
	return nil
}

func (a *app) output(r any, text string) error {
	return a.emit(r, "Codaset · "+plain(strings.TrimSpace(text)))
}

func (a *app) emit(r any, text string) error {
	if a.json {
		if err := json.NewEncoder(os.Stdout).Encode(r); err != nil {
			return api.Failure(1, "output", "Cannot write JSON to stdout.")
		}
		return nil
	}
	if !a.quiet {
		if _, err := fmt.Println(text); err != nil {
			return api.Failure(1, "output", "Cannot write text to stdout.")
		}
	}
	return nil
}

func plain(value string) string {
	// Imported titles can hide or reorder text with format characters (bidi overrides,
	// zero-width spaces) and line separators. JSON keeps the original value.
	return strings.Map(func(r rune) rune {
		if (unicode.IsControl(r) || unicode.In(r, unicode.Cf, unicode.Zl, unicode.Zp)) && r != '\n' && r != '\t' {
			return -1
		}
		return r
	}, value)
}

func (a *app) auth(context.Context, []string) error {
	c := a.client.Context
	return a.print(a.result(c), fmt.Sprintf("%s (%s)\nAccount: %s (%s)\nScopes: %s\nLast import: %s\nDataset: %s",
		c.Host, c.Environment, c.User.Name, c.User.ID, strings.Join(c.Scopes, ", "), c.ImportedAt, c.DatasetID))
}

// login ignores CODASET_TOKEN: it signs in with the browser and confirms the stored credential.
func (a *app) login(cmd *cobra.Command, _ []string) error {
	host, err := api.Host()
	if err != nil {
		return err
	}
	if err := auth.Login(cmd.Context(), host, auth.OpenBrowser, os.Stderr); err != nil {
		return api.AuthFailure(err, host)
	}
	c, err := api.OpenSignedIn(cmd.Context(), "cli")
	if err != nil {
		return err
	}
	a.client = c
	tokenNote()
	return a.output(a.result(c.Context), fmt.Sprintf("Signed in to %s as %s (%s)", c.Context.Host, c.Context.User.Name, c.Context.Environment))
}

func (a *app) logout(cmd *cobra.Command, _ []string) error {
	host, err := api.Host()
	if err != nil {
		return err
	}
	stored, err := auth.Logout(cmd.Context(), host)
	if err != nil {
		return api.AuthFailure(err, host)
	}
	tokenNote()
	text := "Signed out of " + host
	if !stored {
		text = "Not signed in to " + host
	}
	return a.output(a.result(map[string]any{"host": host, "signed_out": stored}), text)
}

// tokenNote warns that the environment credential, not the stored sign-in, is used for commands.
func tokenNote() {
	if strings.TrimSpace(os.Getenv("CODASET_TOKEN")) != "" {
		fmt.Fprintln(os.Stderr, "Codaset: CODASET_TOKEN is set, so commands use it instead of the stored sign-in.")
	}
}

func (a *app) status(ctx context.Context, _ []string) error {
	repo := api.Repo(ctx, "")
	label := "No recognised repository (all projects)"
	if repo.Name != "" {
		label = repo.Name + " (Git) · " + repo.Organisation + " / " + repo.Project
	}
	return a.print(a.result(repo), a.client.Context.Environment+" · "+label)
}

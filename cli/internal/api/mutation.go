package api

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"maps"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"syscall"
	"time"
)

const (
	CreateCard     = "createCard"
	CreateChild    = "createChild"
	EditCard       = "editCard"
	AssignCard     = "assignCard"
	SetParent      = "setParent"
	ReorderChild   = "reorderChild"
	ClaimNextChild = "claimNextChild"
	AddBlocker     = "addBlocker"
	RemoveBlocker  = "removeBlocker"
	AddRelated     = "addRelated"
	RemoveRelated  = "removeRelated"
	MoveCard       = "moveCard"
	RelocateCard   = "relocateCard"
	CloseCard      = "closeCard"
	ReopenCard     = "reopenCard"
	UndoCardAction = "undoCardAction"
	AddComment     = "addComment"
	EditComment    = "editComment"
	DeleteComment  = "deleteComment"
)

// Mutation uses v1 operation IDs and resolved UUIDs. Fields holds the operation's JSON
// properties, including original values or expected history from the caller's read.
type Mutation struct {
	Operation string
	DatasetID string
	CardID    string
	CommentID string
	LinkedID  string `json:",omitempty"` // The other card, only when a link's removal names it in the path.
	DryRun    bool
	Fields    Record
	Key       string
}

func (c *Client) Mutate(ctx context.Context, m Mutation) (Record, error) {
	if err := c.check(m.DatasetID); err != nil {
		return nil, err
	}
	method, path, err := m.endpoint()
	if err != nil {
		return nil, err
	}
	fields := Record{}
	maps.Copy(fields, m.Fields)
	if _, ok := fields["dataset_id"]; ok {
		return nil, Invalid("Pass dataset_id separately.")
	}
	if _, ok := fields["dry_run"]; ok {
		return nil, Invalid("Pass dry_run separately.")
	}
	fields["dataset_id"] = m.DatasetID
	if m.DryRun {
		fields["dry_run"] = true
	}
	body, err := json.Marshal(fields)
	if err != nil {
		return nil, Invalid("Invalid mutation fields.")
	}
	key := m.Key
	if key == "" {
		key = rand.Text()
	} else if !validKey.MatchString(key) {
		return nil, Invalid("Use 1–128 visible ASCII characters for the idempotency key.")
	}
	var result Record
	err = c.request(ctx, method, path, nil, key, body, &result)
	if err == nil {
		err = c.check(result.String("dataset_id"))
	}
	if err == nil && (result["dry_run"] != m.DryRun || result.Object("data") == nil) {
		err = invalidResponse()
	}
	if err != nil {
		var failure *Error
		if errors.As(err, &failure) && (failure.Retryable || failure.Code == "invalid_response") {
			failure.keepKey(key)
		}
		return nil, err
	}
	result["environment"] = c.Context.Environment
	result["confirmation"] = "Saved in Codaset only."
	if m.DryRun {
		result["confirmation"] = "Codaset preview · nothing saved."
	}
	result["idempotency_key"] = key
	return result, nil
}

func (e *Error) keepKey(key string) {
	e.IdempotencyKey = key
	e.Next = "Verify the result. Retry only the identical request with idempotency key " + key + "."
}

var validKey = regexp.MustCompile(`^[!-~]{1,128}$`)

// A pending request older than this is replayed only with its explicit key. Receipts last as
// long as the dataset, so a replay stays safe, but a much later identical command is more likely
// a deliberate repeat than a retry.
const pendingTTL = 24 * time.Hour

// MutateCLI journals the resolved mutation before sending. A retry must bypass preparation: even
// rereading a card after a lost response can change its history. Hold the entry's lock and key
// until delivery succeeds, even if stdout breaks after the commit.
func (c *Client) MutateCLI(ctx context.Context, m Mutation, intent Record, prepare func(*Mutation) error, deliver func(Record) error) error {
	if m.DryRun {
		if err := prepare(&m); err != nil {
			return err
		}
		result, err := c.Mutate(ctx, m)
		if err != nil {
			return err
		}
		return deliver(result)
	}
	if m.Key != "" && !validKey.MatchString(m.Key) {
		return Invalid("Use 1–128 visible ASCII characters for the idempotency key.")
	}
	dir, err := c.pendingDir()
	if err != nil {
		return err
	}
	identity, err := json.Marshal([]any{m.Operation, m.CardID, m.CommentID, intent})
	if err != nil {
		return Invalid("Invalid operation.")
	}
	name := fmt.Sprintf("%x", sha256.Sum256(identity))
	path := filepath.Join(dir, name)
	// Serialise identical invocations only. Unrelated writes in one session run in parallel.
	unlock, err := lockPending(path)
	if err != nil {
		return err
	}
	defer unlock()
	unlockLegacy, err := c.lockLegacyEntry(path)
	if err != nil {
		return err
	}
	defer unlockLegacy()
	data, err := os.ReadFile(path)
	replay := false
	switch {
	case errors.Is(err, os.ErrNotExist):
		if err := prepare(&m); err != nil {
			return err
		}
		if m.Key == "" {
			m.Key = rand.Text()
		}
		data, err = json.Marshal(m)
		if err != nil || cache(path, string(data)) != nil {
			return observationError()
		}
	case err != nil:
		return observationError()
	default:
		saved, ok := readPending(data)
		if !ok || saved.DatasetID != m.DatasetID || saved.Operation != m.Operation || saved.CardID != m.CardID || saved.CommentID != m.CommentID {
			return corruptPending(name)
		}
		if m.Key != "" && m.Key != saved.Key {
			return Failure(7, "pending_operation", "Verify the pending operation and retry with its original key.")
		}
		if info, err := os.Stat(path); m.Key == "" && (err != nil || time.Since(info.ModTime()) > pendingTTL) {
			e := Failure(7, "pending_operation", "An identical "+saved.Operation+" from an earlier run was never confirmed.")
			e.IdempotencyKey = saved.Key
			e.Next = "Verify the card. To finish that write, retry with --idempotency-key " + saved.Key +
				". If it is done or unwanted, run codaset pending discard " + saved.Key + "."
			return e
		}
		m, replay = saved, true
	}
	result, err := c.Mutate(ctx, m)
	var failure *Error
	if err == nil {
		if replay {
			result["replayed"] = true
		}
		if outputErr := deliver(result); outputErr != nil {
			if errors.As(outputErr, &failure) {
				failure.keepKey(m.Key)
			}
			return outputErr
		}
	} else if !errors.As(err, &failure) || failure.IdempotencyKey != "" {
		return err
	} else if replay && !settles(failure) {
		failure.IdempotencyKey = m.Key
		failure.Next += " The pending request is kept: fix the cause and retry the same command, or verify the card and run codaset pending discard " + m.Key + "."
		return err
	}
	os.Remove(path)
	return err
}

// settles reports whether a refusal of a replay proves the request can never apply. Access,
// visibility, request-shape and proxy failures come before the server looks up its receipt, so
// the original request may still have been saved, or may still be waiting to be.
func settles(failure *Error) bool {
	if failure.Exit == 3 {
		return false
	}
	switch failure.Code {
	case "insufficient_scope", "not_found", "invalid_request", "invalid_key", "http_error":
		return false
	}
	return true
}

func readPending(data []byte) (Mutation, bool) {
	var saved Mutation
	decoder := json.NewDecoder(bytes.NewReader(data))
	decoder.UseNumber()
	ok := decoder.Decode(&saved) == nil && !saved.DryRun && validKey.MatchString(saved.Key)
	return saved, ok
}

func corruptPending(name string) error {
	id := name[:12]
	e := Failure(1, "pending_corrupt", "Saved pending operation "+id+" is unreadable.")
	e.Next = "Verify the target card, then run codaset pending discard " + id + "."
	return e
}

func (c *Client) pendingDir() (string, error) {
	root, err := c.datasetDir(c.Context.DatasetID)
	if err != nil {
		return "", err
	}
	dir := filepath.Join(root, "pending")
	if os.MkdirAll(dir, 0700) != nil {
		return "", observationError()
	}
	return dir, nil
}

// lockPending takes the entry's lock without waiting. Lock files are never removed: a process
// that opened one just before its removal would lock a file nobody else can see.
func lockPending(path string) (func(), error) {
	lock, err := os.OpenFile(path+".lock", os.O_CREATE|os.O_RDWR, 0600)
	if err != nil {
		return nil, observationError()
	}
	if syscall.Flock(int(lock.Fd()), syscall.LOCK_EX|syscall.LOCK_NB) != nil {
		lock.Close()
		return nil, Failure(7, "write_in_progress", "An identical Codaset write is in progress. Verify its result first.")
	}
	return func() { lock.Close() }, nil
}

// Pending is a saved request that has not been confirmed. An unreadable one has only its ID.
type Pending struct {
	ID         string    `json:"id"`
	Key        string    `json:"idempotency_key,omitempty"`
	Operation  string    `json:"operation,omitempty"`
	CardID     string    `json:"card_id,omitempty"`
	CommentID  string    `json:"comment_id,omitempty"`
	SavedAt    time.Time `json:"saved_at"`
	Unreadable bool      `json:"unreadable,omitempty"`
	path       string
}

// PendingOperations lists this session's unconfirmed writes in the current dataset.
func (c *Client) PendingOperations() ([]Pending, error) {
	dir, err := c.pendingDir()
	if err != nil {
		return nil, err
	}
	entries, err := os.ReadDir(dir)
	if err != nil {
		return nil, observationError()
	}
	pending := []Pending{}
	for _, entry := range entries {
		name := entry.Name()
		if entry.IsDir() || len(name) != 64 || strings.Contains(name, ".") {
			continue
		}
		info, err := entry.Info()
		if err != nil {
			continue
		}
		p := Pending{ID: name[:12], SavedAt: info.ModTime().UTC().Truncate(time.Second), path: filepath.Join(dir, name)}
		data, err := os.ReadFile(p.path)
		if saved, ok := readPending(data); err == nil && ok {
			p.Key, p.Operation, p.CardID, p.CommentID = saved.Key, saved.Operation, saved.CardID, saved.CommentID
		} else {
			p.Unreadable = true
		}
		pending = append(pending, p)
	}
	return pending, nil
}

// DiscardPending forgets a pending write by its idempotency key or ID. The write may still have
// been saved, so the caller must have verified it first.
func (c *Client) DiscardPending(ref string) error {
	// An unreadable entry has no key, so an empty reference would select it.
	if strings.TrimSpace(ref) == "" {
		return Invalid("Specify the pending write's idempotency key or ID.")
	}
	pending, err := c.PendingOperations()
	if err != nil {
		return err
	}
	for _, p := range pending {
		if ref != p.Key && ref != p.ID {
			continue
		}
		unlock, err := lockPending(p.path)
		if err != nil {
			return err
		}
		defer unlock()
		// The list was read without the lock. The named write may since have been confirmed
		// and an identical one journalled at the same path, so delete only the entry listed.
		data, err := os.ReadFile(p.path)
		if errors.Is(err, os.ErrNotExist) {
			return Failure(4, "not_found", "No pending operation matches "+ref+".")
		}
		if err != nil {
			return observationError()
		}
		if saved, ok := readPending(data); ok != !p.Unreadable || saved.Key != p.Key {
			e := Failure(7, "pending_changed", "Pending operation "+p.ID+" changed while discarding it, so it was kept.")
			e.Next = "Run codaset pending list and verify the card before discarding again."
			return e
		}
		if os.Remove(p.path) != nil {
			return observationError()
		}
		return nil
	}
	return Failure(4, "not_found", "No pending operation matches "+ref+".")
}

func (m Mutation) endpoint() (string, string, error) {
	if m.Operation == CreateCard && m.CardID == "" {
		return http.MethodPost, "cards", nil
	}
	if !uuid.MatchString(m.CardID) {
		return "", "", Invalid("Specify a resolved Codaset card UUID.")
	}
	path := "cards/" + m.CardID
	switch m.Operation {
	case EditCard:
		return http.MethodPatch, path, nil
	case CreateChild:
		return http.MethodPost, path + "/children", nil
	case AssignCard:
		return http.MethodPost, path + "/assign", nil
	case SetParent:
		return http.MethodPost, path + "/parent", nil
	case ReorderChild:
		return http.MethodPost, path + "/children/reorder", nil
	case ClaimNextChild:
		return http.MethodPost, path + "/next-child/claim", nil
	case AddBlocker:
		return http.MethodPost, path + "/blockers", nil
	case AddRelated:
		return http.MethodPost, path + "/related", nil
	case RemoveBlocker, RemoveRelated:
		if !uuid.MatchString(m.LinkedID) {
			return "", "", Invalid("Specify a resolved UUID for the other card.")
		}
		section := "/blockers/"
		if m.Operation == RemoveRelated {
			section = "/related/"
		}
		return http.MethodDelete, path + section + m.LinkedID, nil
	case MoveCard:
		return http.MethodPost, path + "/move", nil
	case RelocateCard:
		return http.MethodPost, path + "/relocate", nil
	case CloseCard:
		return http.MethodPost, path + "/close", nil
	case ReopenCard:
		return http.MethodPost, path + "/reopen", nil
	case UndoCardAction:
		return http.MethodPost, path + "/undo", nil
	case AddComment:
		return http.MethodPost, path + "/comments", nil
	case EditComment, DeleteComment:
		if !uuid.MatchString(m.CommentID) {
			return "", "", Invalid("Specify a resolved Codaset comment UUID.")
		}
		method := http.MethodPatch
		if m.Operation == DeleteComment {
			method = http.MethodDelete
		}
		return method, path + "/comments/" + m.CommentID, nil
	default:
		return "", "", Invalid("Unknown mutation.")
	}
}

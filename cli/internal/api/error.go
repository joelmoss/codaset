package api

import (
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"
)

type Error struct {
	Exit           int    `json:"-"`
	Code           string `json:"code"`
	Message        string `json:"message"`
	Retryable      bool   `json:"retryable"`
	Next           string `json:"next"`
	IdempotencyKey string `json:"idempotency_key,omitempty"`
	// Where a signed-in person finishes an action that only a person can confirm, and what they see.
	ReviewURL  string   `json:"review_url,omitempty"`
	Cards      []Record `json:"cards,omitempty"`
	Candidates *Page    `json:"-"`
}

func (e *Error) Error() string {
	text := e.Message + " " + e.Next
	for _, card := range e.Cards {
		text += "\n"
		if number := card.String("number"); number != "" {
			text += number + "  "
		}
		text += fmt.Sprintf("%s  %q", card.String("id"), card.String("title"))
		if relation := card.String("relation"); relation != "" {
			text += " (" + strings.ReplaceAll(relation, "_", " ") + ")"
		}
	}
	return text
}

func Failure(exit int, code, message string) *Error {
	next := map[int]string{
		1:   "Check the server response and CLI version.",
		2:   "See --help for usage.",
		3:   "Run codaset auth login, or set CODASET_TOKEN to a valid credential.",
		4:   "Check the card number, reference or UUID and your access.",
		5:   "Check your scopes and membership.",
		6:   "Check the input and available actions.",
		7:   "Read the current data again before making changes.",
		8:   "Check CODASET_HOST and retry later.",
		130: "Run the command again when ready.",
	}
	failure := &Error{Exit: exit, Code: code, Message: message, Retryable: exit == 8, Next: next[exit]}
	if code == "stale_dataset" {
		failure.Next = "Discard IDs, cursors and Undo tokens. Read context and the target again. Start a new operation with a new key."
	}
	return failure
}

// Interrupted replaces an error cut short by Ctrl-C, but keeps a pending write's key.
func Interrupted(err error) *Error {
	failure := Failure(130, "interrupted", "Interrupted.")
	var cause *Error
	if errors.As(err, &cause) && cause.IdempotencyKey != "" {
		failure.keepKey(cause.IdempotencyKey)
	}
	return failure
}

func Invalid(message string) *Error { return Failure(2, "invalid_arguments", message) }

func UnobservedDataset(read, key string) *Error {
	e := Failure(7, "unobserved_dataset", "Read the dataset in this session before writing.")
	// A first attempt sent no key, so there is nothing to retry yet.
	if key == "" {
		e.Next = "Run " + read + " and read the target, then make the change."
		return e
	}
	e.Next = "Run " + read + " and read the target. Before retrying, verify the result and compare the dataset ID with the original. " +
		"Only if the IDs match, retry the identical request with the original key."
	e.IdempotencyKey = key
	return e
}

func invalidResponse() *Error {
	return Failure(1, "invalid_response", "Unexpected response from Codaset.")
}

func responseError(res *http.Response) *Error {
	exit := map[int]int{401: 3, 404: 4, 403: 5, 422: 6, 409: 7, 429: 8, 408: 8}[res.StatusCode]
	if res.StatusCode >= 500 {
		exit = 8
	}
	if exit == 0 {
		exit = 1
	}
	failure := Failure(exit, "http_error", res.Status)
	var body struct {
		Error Error `json:"error"`
	}
	if json.NewDecoder(res.Body).Decode(&body) == nil && body.Error.Code != "" && body.Error.Message != "" {
		failure = Failure(exit, body.Error.Code, body.Error.Message)
		failure.Retryable = body.Error.Retryable
		if body.Error.ReviewURL != "" {
			failure.ReviewURL = body.Error.ReviewURL
			failure.Cards = body.Error.Cards
			failure.Next = "A person must review and finish this at " + failure.ReviewURL + " Do not try to confirm it another way."
		}
	}
	return failure
}

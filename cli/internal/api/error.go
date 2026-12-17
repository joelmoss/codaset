package api

import (
	"encoding/json"
	"net/http"
)

type Error struct {
	Exit       int    `json:"-"`
	Code       string `json:"code"`
	Message    string `json:"message"`
	Retryable  bool   `json:"retryable"`
	Next       string `json:"next"`
	Candidates *Page  `json:"-"`
}

func (e *Error) Error() string { return e.Message + " " + e.Next }

func Failure(exit int, code, message string) *Error {
	next := map[int]string{
		1:   "Check the server response and CLI version.",
		2:   "See --help for usage.",
		3:   "Set CODASET_TOKEN to a valid credential.",
		4:   "Check the reference and your access.",
		5:   "Check your scopes and membership.",
		6:   "Check the input and available actions.",
		7:   "Read the current data again before making changes.",
		8:   "Check CODASET_HOST and retry later.",
		130: "Run the command again when ready.",
	}
	return &Error{Exit: exit, Code: code, Message: message, Retryable: exit == 8, Next: next[exit]}
}

func Invalid(message string) *Error { return Failure(2, "invalid_arguments", message) }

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
		failure.Code = body.Error.Code
		failure.Message = body.Error.Message
		failure.Retryable = body.Error.Retryable
	}
	return failure
}

package api

import (
	"io"
	"net/http"
	"strings"
	"testing"
)

func TestUnobservedDatasetMentionsAKeyOnlyWhenSent(t *testing.T) {
	first := UnobservedDataset("get_context", "")
	if strings.Contains(first.Next, "key") || !strings.Contains(first.Next, "get_context") || first.IdempotencyKey != "" {
		t.Error(first.Next)
	}
	retry := UnobservedDataset("get_context", "comment-once")
	if !strings.Contains(retry.Next, "original key") || retry.IdempotencyKey != "comment-once" {
		t.Error(retry.Next)
	}
}

func TestAConfirmationNamesThePageAPersonFinishesItOn(t *testing.T) {
	const page = "https://codaset.test/cards/1/confirmation?perform=close"
	body := `{"error":{"code":"confirmation_needed","message":"1 child is open.","retryable":false,"review_url":"` + page + `","cards":[{"id":"2","number":"CODA-2","title":"Still open","relation":"open_child"}]}}`
	failure := responseError(&http.Response{StatusCode: 422, Body: io.NopCloser(strings.NewReader(body))})
	if failure.Exit != 6 || failure.ReviewURL != page || len(failure.Cards) != 1 || !strings.Contains(failure.Next, page) || !strings.Contains(failure.Error(), `CODA-2  2  "Still open" (open child)`) {
		t.Errorf("%+v", failure)
	}
}

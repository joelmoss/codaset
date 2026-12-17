package api

import (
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

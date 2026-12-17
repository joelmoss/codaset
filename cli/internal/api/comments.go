package api

import (
	"context"
	"crypto/sha256"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

func (c *Client) commentPath(id string) (string, error) {
	if !uuid.MatchString(id) {
		return "", Invalid("Specify a comment UUID.")
	}
	root, err := c.datasetDir(c.Context.DatasetID)
	if err != nil {
		return "", observationError()
	}
	return filepath.Join(root, "comments", strings.ToLower(id)), nil
}

// Keep only the parent UUID and a digest. v1 scopes discussions to a card, and editing must not
// silently overwrite a change since the user last read the discussion.
func (c *Client) RememberComments(comments []Record) error {
	for _, row := range comments {
		path, err := c.commentPath(row.String("id"))
		if err != nil {
			return err
		}
		if err := cache(path, fmt.Sprintf("%s %x", row.String("card_id"), sha256.Sum256([]byte(row.String("body"))))); err != nil {
			return err
		}
	}
	return nil
}

func (c *Client) CommentParent(id string) (string, string, error) {
	path, err := c.commentPath(id)
	if err != nil {
		return "", "", err
	}
	data, err := os.ReadFile(path)
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return "", "", observationError()
	}
	parent, digest, _ := strings.Cut(string(data), " ")
	return parent, digest, nil
}

func (c *Client) OriginalComment(ctx context.Context, cardID, id string) (Record, error) {
	parent, digest, err := c.CommentParent(id)
	if err != nil {
		return nil, err
	}
	if cardID == "" {
		cardID = parent
	}
	if cardID == "" {
		return nil, Invalid("Read card comments first.")
	}
	if digest == "" || !strings.EqualFold(parent, cardID) {
		return nil, Failure(7, "field_conflict", "Read card comments on the target card before writing.")
	}
	page, err := c.Discussion(ctx, cardID, "comments", Pagination{Limit: 100, All: true})
	if err != nil {
		return nil, err
	}
	for _, row := range page.Data {
		if strings.EqualFold(row.String("id"), id) && strings.EqualFold(row.String("card_id"), cardID) {
			body, ok := row["body"].(string)
			if !ok {
				return nil, invalidResponse()
			}
			if fmt.Sprintf("%x", sha256.Sum256([]byte(body))) != digest {
				return nil, Failure(7, "field_conflict", "Comment changed. Read card comments again.")
			}
			return row, nil
		}
	}
	return nil, Failure(4, "not_found", "No matching comment on that card.")
}

package api

import (
	"crypto/sha256"
	"fmt"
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

// Keep only the parent UUID and a digest. v1 scopes discussions to a card, and editing
// must not silently overwrite a change since the user last read the discussion.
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

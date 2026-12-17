package api

import (
	"context"
	_ "embed"
	"encoding/json"
	"net/url"
	"os/exec"
	"strings"
)

// The snapshot validation suite checks this standalone manifest against both
// providers' import configuration. No seed files are needed at runtime.
//
//go:embed repositories.json
var manifest []byte

var repositories map[string]Repository

func init() {
	if err := json.Unmarshal(manifest, &repositories); err != nil {
		panic(err)
	}
}

type Repository struct {
	Name         string `json:"repository"`
	Provider     string `json:"provider"`
	Origin       string `json:"origin"`
	Project      string `json:"project"`
	Organisation string `json:"organisation"`
}

func Repo(ctx context.Context, explicit string) Repository {
	name := strings.ToLower(explicit)
	origin := "explicit"
	if name == "" {
		name = remote(ctx)
		origin = "git"
	}
	repo, ok := repositories[name]
	if !ok {
		return Repository{Origin: "none"}
	}
	repo.Name, repo.Origin = name, origin
	return repo
}

func remote(ctx context.Context) string {
	out, err := exec.CommandContext(ctx, "git", "remote", "get-url", "--all", "origin").Output()
	if err != nil {
		return ""
	}
	raw := strings.ToLower(strings.TrimSpace(string(out)))
	if strings.Contains(raw, "\n") {
		return ""
	}
	if strings.HasPrefix(raw, "git@github.com:") {
		raw = "ssh://git@github.com/" + strings.TrimPrefix(raw, "git@github.com:")
	}
	u, err := url.Parse(raw)
	if err != nil || u.Hostname() != "github.com" || (u.Scheme != "https" && u.Scheme != "ssh" && u.Scheme != "git") {
		return ""
	}
	return strings.TrimSuffix(strings.Trim(u.Path, "/"), ".git")
}

func (c *Client) ProjectFor(ctx context.Context, repo Repository) (string, error) {
	project, _, err := c.RepoScope(ctx, repo)
	return project, err
}

// RepoScope returns the project and organisation UUIDs of a recognised repository.
func (c *Client) RepoScope(ctx context.Context, repo Repository) (string, string, error) {
	if repo.Project == "" {
		return "", "", nil
	}
	org, err := c.Lookup(ctx, "organisations", repo.Organisation, "")
	if err != nil {
		return "", "", err
	}
	project, err := c.Lookup(ctx, "projects", repo.Project, org.String("id"))
	if err != nil {
		return "", "", err
	}
	return project.String("id"), org.String("id"), nil
}

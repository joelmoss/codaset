package main

import (
	"archive/tar"
	"compress/gzip"
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/joelmoss/codaset/cli/internal/api"
	"github.com/spf13/cobra"
)

const latestRelease = "https://api.github.com/repos/joelmoss/codaset/releases/latest"

func (a *app) updateCommand() *cobra.Command {
	return &cobra.Command{
		Use: "update", Short: "Update this executable to the latest stable GitHub release", Args: cobra.NoArgs,
		RunE: func(cmd *cobra.Command, _ []string) error {
			path, err := os.Executable()
			if err != nil {
				return api.Failure(1, "update", err.Error())
			}
			// Never use the authenticated Codaset client for release downloads.
			client := &http.Client{Timeout: 2 * time.Minute}
			next, err := update(cmd.Context(), client, path, version)
			if err != nil {
				return api.Failure(1, "update", err.Error())
			}
			message := "Already up to date (" + version + ")."
			if next != version {
				message = "Updated from " + version + " to " + next + "."
			}
			return a.output(a.result(map[string]string{"previous_version": version, "version": next}), message)
		},
	}
}

func stableVersion(v string) ([3]uint64, bool) {
	var numbers [3]uint64
	parts := strings.Split(v, ".")
	if len(parts) != len(numbers) {
		return numbers, false
	}
	for i, part := range parts {
		n, err := strconv.ParseUint(part, 10, 64)
		if err != nil || strconv.FormatUint(n, 10) != part {
			return numbers, false
		}
		numbers[i] = n
	}
	return numbers, true
}

func releaseFile(ctx context.Context, client *http.Client, url string) (io.ReadCloser, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		return nil, err
	}
	res, err := client.Do(req)
	if err != nil {
		return nil, fmt.Errorf("cannot download from GitHub: %w", err)
	}
	if res.StatusCode != http.StatusOK {
		res.Body.Close()
		return nil, fmt.Errorf("GitHub release request failed: %s", res.Status)
	}
	return res.Body, nil
}

func update(ctx context.Context, client *http.Client, path, current string) (string, error) {
	installed, ok := stableVersion(current)
	if !ok {
		return "", errors.New("Only stable releases can update themselves. Use the install script instead.")
	}
	body, err := releaseFile(ctx, client, latestRelease)
	if err != nil {
		return "", err
	}
	defer body.Close()
	var release struct {
		Tag    string `json:"tag_name"`
		Assets []struct{ Name, Digest string }
	}
	if err := json.NewDecoder(io.LimitReader(body, 1<<20)).Decode(&release); err != nil {
		return "", fmt.Errorf("cannot read GitHub release: %w", err)
	}
	next, tagged := strings.CutPrefix(release.Tag, "v")
	latest, ok := stableVersion(next)
	if !tagged || !ok {
		return "", errors.New("GitHub did not return a stable release tag.")
	}
	if slices.Compare(latest[:], installed[:]) <= 0 {
		return current, nil
	}
	name := "codaset_" + runtime.GOOS + "_" + runtime.GOARCH + ".tar.gz"
	for _, asset := range release.Assets {
		if asset.Name != name || !strings.HasPrefix(asset.Digest, "sha256:") {
			continue
		}
		url := "https://github.com/joelmoss/codaset/releases/download/" + release.Tag + "/" + name
		path, err := filepath.EvalSymlinks(path)
		if err != nil {
			return "", err
		}
		original, err := os.Stat(path)
		if err != nil {
			return "", err
		}
		archive, err := releaseFile(ctx, client, url)
		if err != nil {
			return "", err
		}
		defer archive.Close()
		return next, replaceExecutable(path, original, archive, asset.Digest)
	}
	return "", fmt.Errorf("GitHub release is missing %s or its SHA256 digest", name)
}

func replaceExecutable(path string, original os.FileInfo, archive io.Reader, digest string) error {
	hash := sha256.New()
	compressed := io.TeeReader(archive, hash)
	gz, err := gzip.NewReader(compressed)
	if err != nil {
		return err
	}
	defer gz.Close()
	files := tar.NewReader(gz)
	header, err := files.Next()
	if err != nil || header.Name != "codaset" || header.Typeflag != tar.TypeReg || header.Size <= 0 || header.Size > 128<<20 {
		return errors.New("Expected a standalone codaset executable in the release archive.")
	}
	// Stage beside the executable so the final rename is atomic, even when /tmp is on another volume.
	file, err := os.CreateTemp(filepath.Dir(path), ".codaset-*")
	if err != nil {
		return err
	}
	defer os.Remove(file.Name())
	_, copyErr := io.Copy(file, files)
	if err := errors.Join(copyErr, file.Close()); err != nil {
		return err
	}
	// The digest covers the entire compressed asset, including bytes past the tar entry.
	if _, err := io.Copy(io.Discard, compressed); err != nil {
		return err
	}
	if fmt.Sprintf("sha256:%x", hash.Sum(nil)) != digest {
		return errors.New("Release archive checksum mismatch. The installed executable is unchanged.")
	}
	current, err := os.Stat(path)
	if err != nil {
		return err
	}
	if !os.SameFile(original, current) {
		return errors.New("The executable changed during download. Run codaset update again.")
	}
	if err := os.Chmod(file.Name(), original.Mode().Perm()); err != nil {
		return err
	}
	return os.Rename(file.Name(), path)
}

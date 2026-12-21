package main

import (
	"archive/tar"
	"bytes"
	"compress/gzip"
	"crypto/sha256"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

type releaseTransport func(*http.Request) (*http.Response, error)

func (f releaseTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	return f(req)
}

func TestUpdate(t *testing.T) {
	var archive bytes.Buffer
	gz := gzip.NewWriter(&archive)
	files := tar.NewWriter(gz)
	binary := "#!/bin/sh\necho 'codaset version 1.10.0'\n"
	if err := files.WriteHeader(&tar.Header{Name: "codaset", Size: int64(len(binary)), Mode: 0o755}); err != nil {
		t.Fatal(err)
	}
	if _, err := io.WriteString(files, binary); err != nil {
		t.Fatal(err)
	}
	if err := files.Close(); err != nil {
		t.Fatal(err)
	}
	if err := gz.Close(); err != nil {
		t.Fatal(err)
	}
	name := fmt.Sprintf("codaset_%s_%s.tar.gz", runtime.GOOS, runtime.GOARCH)
	digest := fmt.Sprintf("sha256:%x", sha256.Sum256(archive.Bytes()))
	for _, tc := range []struct {
		name, tag, digest, errText string
		download                   bool
	}{
		{"upgrade", "v1.10.0", digest, "", true},
		{"already installed", "v1.9.9", digest, "", false},
		{"older", "v1.9.8", digest, "", false},
		{"unstable", "v1.10.0-beta", digest, "stable release", false},
		{"missing digest", "v1.10.0", "", "digest", false},
		{"wrong digest", "v1.10.0", "sha256:" + strings.Repeat("0", 64), "checksum mismatch", true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			dir := t.TempDir()
			target := filepath.Join(dir, "original")
			link := filepath.Join(dir, "codaset")
			if err := os.WriteFile(target, []byte("#!/bin/sh\necho 'codaset version 1.9.9'\n"), 0o700); err != nil {
				t.Fatal(err)
			}
			if err := os.Symlink(target, link); err != nil {
				t.Fatal(err)
			}
			client := &http.Client{Transport: releaseTransport(func(req *http.Request) (*http.Response, error) {
				var body io.Reader
				switch req.URL.String() {
				case latestRelease:
					body = strings.NewReader(fmt.Sprintf(`{"tag_name":%q,"assets":[{"name":"checksums.txt"},{"name":%q,"digest":%q}]}`, tc.tag, name, tc.digest))
				case "https://github.com/joelmoss/codaset/releases/download/v1.10.0/" + name:
					if !tc.download {
						t.Fatal("unexpected archive download")
					}
					body = bytes.NewReader(archive.Bytes())
				default:
					t.Fatalf("unexpected URL %s", req.URL)
				}
				return &http.Response{StatusCode: 200, Body: io.NopCloser(body)}, nil
			})}
			next, err := update(t.Context(), client, link, "1.9.9")
			if tc.errText != "" && (err == nil || !strings.Contains(err.Error(), tc.errText)) {
				t.Fatalf("expected %q, got %v", tc.errText, err)
			}
			want := "1.9.9"
			if tc.name == "upgrade" {
				want = "1.10.0"
			}
			if tc.errText == "" && (err != nil || next != want) {
				t.Fatalf("expected %s, got %s, %v", want, next, err)
			}
			if output, err := exec.Command(target, "--version").Output(); err != nil || string(output) != "codaset version "+want+"\n" {
				t.Fatalf("installed version: %q %v", output, err)
			}
			if dest, err := os.Readlink(link); err != nil || dest != target {
				t.Fatal("replaced the symlink instead of its target")
			}
		})
	}
}

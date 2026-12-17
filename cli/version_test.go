package main_test

import (
	"os/exec"
	"path/filepath"
	"testing"
)

func TestVersion(t *testing.T) {
	s := setup(t, nil)
	if output := s.run(0, "--version"); output != "codaset version dev\n" {
		t.Errorf("unreleased build: %q", output)
	}

	// GoReleaser stamps the tag through the same linker flag.
	released := filepath.Join(t.TempDir(), "codaset")
	build := exec.Command("go", "build", "-ldflags", "-X main.version=1.2.3", "-o", released, ".")
	if output, err := build.CombinedOutput(); err != nil {
		t.Fatalf("build: %v %s", err, output)
	}
	output, err := exec.Command(released, "--version").Output()
	if err != nil || string(output) != "codaset version 1.2.3\n" {
		t.Errorf("released build: %q %v", output, err)
	}
}

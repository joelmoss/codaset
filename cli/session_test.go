package main_test

import (
	"io"
	"net/http"
	"os"
	"strings"
	"syscall"
	"testing"
	"time"
)

func TestNewSessionRetryAdviceRestoresTheSession(t *testing.T) {
	s := setup(t, nil)
	got := s.invoke("second", "", nil, 7, "card", "comment", card, "--body", "Hi", "--json")
	if !strings.Contains(got, "unobserved_dataset") || !strings.Contains(got, "CODASET_SESSION") || strings.Contains(got, "original key") {
		t.Fatal(got)
	}
}

func TestInterruptStopsReadingStdin(t *testing.T) {
	read := make(chan struct{}, 1)
	s := setup(t, map[string]http.HandlerFunc{
		"/api/v1/context": func(w http.ResponseWriter, r *http.Request) {
			io.WriteString(w, identity)
			select {
			case read <- struct{}{}:
			default:
			}
		},
	})
	s.run(0, "status")
	<-read
	// An OS pipe, so Wait does not also wait for a stdin copier that never ends.
	stdin, writer, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	defer writer.Close()
	cmd, _, diag := s.start(stdin, "card", "comment", card, "--body-file", "-")
	stdin.Close()
	<-read
	time.Sleep(200 * time.Millisecond) // Let it block on stdin.
	cmd.Process.Signal(syscall.SIGINT)
	done := make(chan struct{})
	go func() { cmd.Wait(); close(done) }()
	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("Ctrl-C did not stop reading stdin")
	}
	if cmd.ProcessState.ExitCode() != 130 || !strings.Contains(diag.String(), "Interrupted") {
		t.Fatalf("%d %s", cmd.ProcessState.ExitCode(), diag)
	}
}

func TestCommentWithoutKnownCardSuggestsCardFlag(t *testing.T) {
	s := setup(t, nil)
	s.run(0, "status")
	for _, args := range [][]string{{"comment", "delete", org}, {"comment", "edit", org, "--body", "A3"}} {
		if got := s.run(2, args...); !strings.Contains(got, "--card") {
			t.Error(got)
		}
	}
}

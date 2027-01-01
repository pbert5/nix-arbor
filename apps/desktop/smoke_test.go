package main

import (
	"crypto/rand"
	"net/http"
	"net/http/httptest"
	"os"
	"testing"
)

// Run with the just-built image IDs. Disjoint runtime paths and labels keep
// this test separate from all selected releases and interactive sessions.
func TestBuiltDesktops(t *testing.T) {
	desktop, relay := os.Getenv("ARBOR_TEST_XFCE"), os.Getenv("ARBOR_TEST_RELAY")
	if desktop == "" || relay == "" {
		t.Skip("run tools/arbor/apps build desktop on R640")
	}
	dir, err := os.MkdirTemp(os.Getenv("XDG_RUNTIME_DIR"), "desktop-test-")
	if err != nil {
		t.Fatal(err)
	}
	defer os.RemoveAll(dir)
	l := lab{clients: os.Getenv("ARBOR_TEST_CLIENTS"), sessions: map[string]*session{}, disabled: map[string]bool{}, runtime: dir, state: dir, desktop: desktop, relay: relay, label: "test-" + rand.Text()}
	for _, profile := range profiles[:3] {
		t.Run(profile, func(t *testing.T) {
			id := key("fixture", profile)
			l.Lock()
			err := l.start(id, profile)
			l.Unlock()
			if err != nil {
				t.Fatal(err)
			}
			defer func() {
				if err := l.stop(id); err != nil {
					t.Error(err)
				}
			}()
			s := l.sessions[id]
			r := httptest.NewRequest("GET", "https://arbor.home.arpa/desktop/open/"+profile+"/", nil)
			r.Header.Set("X-Desktop-Grant", "1")
			r.Header.Set("X-Desktop-Uid", "fixture")
			w := httptest.NewRecorder()
			l.ServeHTTP(w, r)
			if w.Code != http.StatusOK || w.Body.Len() == 0 {
				t.Fatal("client HTTP", w.Code)
			}
			r.Header.Set("X-Desktop-Uid", "different")
			w = httptest.NewRecorder()
			l.ServeHTTP(w, r)
			if w.Code != http.StatusForbidden {
				t.Fatal("cross-user desktop access")
			}
			out, err := docker("", "inspect", "--format", "{{.HostConfig.NetworkMode}} {{.HostConfig.Privileged}} {{.HostConfig.ReadonlyRootfs}} {{len .HostConfig.Binds}}", s.ids[0])
			if err != nil || out != "none false true 0" {
				t.Fatalf("isolation check: %q %v", out, err)
			}
		})
	}
}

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
			err := l.start("fixture", profile)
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

// Exercise the production cleanup paths with randomly namespaced test homes.
func TestBuiltDesktopsPersistentHome(t *testing.T) {
	desktop, relay := os.Getenv("ARBOR_TEST_XFCE"), os.Getenv("ARBOR_TEST_RELAY")
	if desktop == "" || relay == "" {
		t.Skip("run tools/arbor/apps build desktop on R640")
	}
	dir, err := os.MkdirTemp(os.Getenv("XDG_RUNTIME_DIR"), "desktop-test-")
	if err != nil {
		t.Fatal(err)
	}
	defer os.RemoveAll(dir)
	l := lab{sessions: map[string]*session{}, disabled: map[string]bool{}, runtime: dir, state: t.TempDir(), desktop: desktop, relay: relay, label: "test-" + rand.Text()}
	defer func() {
		for id := range l.sessions {
			if err := l.stop(id); err != nil {
				t.Error(err)
			}
		}
		for _, uid := range []string{"first", "second"} {
			if _, err := docker("", "volume", "inspect", l.adminHome(uid)); err == nil {
				if _, err := docker("", "volume", "rm", l.adminHome(uid)); err != nil {
					t.Error(err)
				}
			}
		}
	}()
	action := func(uid, route string) {
		t.Helper()
		t.Log(uid, route)
		r := httptest.NewRequest("POST", "https://arbor.home.arpa/desktop/"+route, nil)
		r.Header.Set("Origin", "https://arbor.home.arpa")
		r.Header.Set("X-Desktop-Grant", "1")
		r.Header.Set("X-Desktop-Admin", "1")
		r.Header.Set("X-Desktop-Action", "1")
		r.Header.Set("X-Desktop-Uid", uid)
		w := httptest.NewRecorder()
		l.ServeHTTP(w, r)
		if w.Code != http.StatusNoContent {
			t.Fatalf("%s returned %d", route, w.Code)
		}
	}
	check := func(uid, profile, script string) {
		t.Helper()
		cid := l.sessions[key(uid, profile)].ids[0]
		if _, err := docker("", "exec", cid, "sh", "-ec", script); err != nil {
			t.Fatalf("home check in %s: %v", profile, err)
		}
	}
	const saved = `test "$(cat "$HOME/Desktop/proof")" = kept && test -x "$HOME/.local/bin/proof" && test -f "$HOME/.config/arbor-test"`
	const absent = `test ! -e "$HOME/Desktop/proof"`
	action("first", "start/xpra-admin")
	const personal = `test ! -L "$HOME/.local/bin/jq" && test "$(cat "$HOME/.local/bin/jq")" = personal`
	check("first", "xpra-admin", `mkdir -p "$HOME/.local/bin"; echo personal >"$HOME/.local/bin/jq"; chmod +x "$HOME/.local/bin/jq"`)
	check("first", "xpra-admin", `mkdir -p "$HOME/Desktop" "$HOME/.local/bin" "$HOME/.config"; echo kept >"$HOME/Desktop/proof"; touch "$HOME/.config/arbor-test" "$HOME/.local/bin/proof"; chmod +x "$HOME/.local/bin/proof"`)
	action("first", "stop/xpra-admin")
	action("first", "start/selkies-admin")
	check("first", "selkies-admin", `selkies-proot link; /tmp/selkies-tools/jq -n -e true; /tmp/selkies-tools/ncat --version; /tmp/selkies-tools/proot --version; command -v proot-apps`)
	check("first", "selkies-admin", personal)
	check("first", "selkies-admin", saved)
	action("first", "disable/selkies-admin")
	action("first", "enable/selkies-admin")
	action("first", "start/guacamole-admin")
	check("first", "guacamole-admin", saved)

	// Simulate the broker exiting with Guacamole still attached. A fresh
	// registry has only the Docker labels to find and remove old containers.
	old := l.sessions[key("first", "guacamole-admin")]
	old.ssh.Close()
	old.transport.CloseIdleConnections()
	l.sessions = map[string]*session{}
	if err := l.init(); err != nil {
		t.Fatal(err)
	}
	action("first", "start/xpra-admin")
	check("first", "xpra-admin", saved)
	id := key("first", "xpra-admin")
	l.sessions[id].last.Store(0)
	l.reapOnce()
	if l.sessions[id] != nil {
		t.Fatal("expired desktop still running")
	}
	action("second", "start/xpra-admin")
	check("second", "xpra-admin", absent)
	action("first", "start/xpra")
	check("first", "xpra", absent)
	check("first", "xpra", `touch "$HOME/temporary"`)
	action("first", "stop/xpra")
	action("first", "start/xpra")
	check("first", "xpra", `test ! -e "$HOME/temporary"`)
	action("first", "start/xpra-admin")
	check("first", "xpra-admin", saved)
	action("first", "start/selkies-admin")
	check("first", "selkies-admin", saved)
	check("first", "selkies-admin", `touch "$HOME/concurrent"`)
	check("first", "xpra-admin", `test -f "$HOME/concurrent"`)
	check("first", "xpra-admin", personal)
}

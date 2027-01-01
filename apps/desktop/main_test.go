package main

import (
	"context"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
)

func TestGrants(t *testing.T) {
	l := lab{state: t.TempDir(), sessions: map[string]*session{}, disabled: map[string]bool{}}
	l.sessions[key("one", "xpra")] = &session{profile: "xpra"}
	const origin = "https://arbor.home.arpa"
	request := func(method, path, uid, grant, admin, site, action string, status int) string {
		t.Helper()
		r := httptest.NewRequest(method, origin+"/desktop/"+path, nil)
		r.Header.Set("X-Desktop-Uid", uid)
		r.Header.Set("X-Desktop-Grant", grant)
		r.Header.Set("X-Desktop-Admin", admin)
		r.Header.Set("Origin", site)
		r.Header.Set("X-Desktop-Action", action)
		r.Header.Set("X-Authentik-Username", "akadmin")
		w := httptest.NewRecorder()
		l.ServeHTTP(w, r)
		if w.Code != status {
			t.Fatalf("%s: got %d, expected %d", path, w.Code, status)
		}
		return w.Body.String()
	}
	request("GET", "status", "", "1", "1", "", "", 403)
	request("GET", "status", "one", "0", "1", "", "", 403)
	basic := request("GET", "status", "one", "1", "0", "", "", 200)
	if !strings.Contains(basic, `"Running":true`) || strings.Contains(basic, "-admin") {
		t.Fatal(basic)
	}
	other := request("GET", "status", "two", "1", "1", "", "", 200)
	if strings.Contains(other, `"Running":true`) || !strings.Contains(other, "-admin") {
		t.Fatal(other)
	}
	request("GET", "open/xpra/", "two", "1", "1", "", "", 403)
	request("GET", "open/xpra-admin/", "one", "1", "0", "", "", 403)
	request("POST", "start/selkies-admin", "one", "1", "0", origin, "1", 403)
	request("POST", "disable/selkies", "one", "1", "0", origin, "1", 403)
	request("POST", "disable/selkies", "one", "1", "1", "https://other.test", "1", 403)
	request("POST", "disable/selkies", "one", "1", "1", origin, "", 403)
	request("POST", "disable/unknown", "one", "1", "1", origin, "1", 403)
	request("POST", "disable/selkies", "one", "1", "1", origin, "1", 204)
	request("POST", "start/selkies", "two", "1", "1", origin, "1", 403)
	request("POST", "enable/selkies", "one", "1", "1", origin, "1", 204)
	if l.disabled["selkies"] {
		t.Fatal("still disabled")
	}
}

func TestPeer(t *testing.T) {
	path := t.TempDir() + "/socket"
	listener, err := net.Listen("unix", path)
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	c, err := net.Dial("unix", path)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	accepted, err := listener.Accept()
	if err != nil {
		t.Fatal(err)
	}
	defer accepted.Close()
	uid := uint32(os.Getuid())
	if !trusted(accepted, uid) || trusted(accepted, uid+1) {
		t.Fatal("peer credentials")
	}
}

func TestUpgradeRequiresOrigin(t *testing.T) {
	l := lab{}
	r := httptest.NewRequest(http.MethodGet, "https://arbor.home.arpa/desktop/status", nil)
	r.Header.Set("X-Desktop-Grant", "1")
	r.Header.Set("X-Desktop-Uid", "user")
	r.Header.Set("Upgrade", "websocket")
	w := httptest.NewRecorder()
	l.ServeHTTP(w, r)
	if w.Code != 403 {
		t.Fatal(w.Code)
	}
}

// A session can control its data endpoint. It cannot replace the client
// bundle, redirect nginx, set a browser cookie or supply executable script.
func TestClientBoundary(t *testing.T) {
	root := t.TempDir()
	if err := os.Mkdir(root+"/selkies", 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(root+"/selkies/index.html", []byte("release"), 0600); err != nil {
		t.Fatal(err)
	}
	sock := root + "/server"
	listener, err := net.Listen("unix", sock)
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	backend := http.Server{Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Cookie") != "" || r.Header.Get("X-Desktop-Uid") != "" {
			t.Error("forwarded private request headers")
		}
		w.Header().Set("Content-Type", "text/javascript")
		w.Header().Set("Set-Cookie", "untrusted=1")
		w.Header().Set("X-Accel-Redirect", "/")
		w.Header().Set("Service-Worker-Allowed", "/")
		w.Write([]byte("data"))
	})}
	go backend.Serve(listener)
	defer backend.Close()
	s := session{profile: "selkies", transport: &http.Transport{DialContext: func(context.Context, string, string) (net.Conn, error) { return net.Dial("unix", sock) }}}
	for _, path := range []string{"", "api/status", "../invalid"} {
		r := httptest.NewRequest("GET", "https://arbor.home.arpa/desktop/open/selkies/"+path, nil)
		r.Header.Set("Cookie", "private")
		r.Header.Set("X-Desktop-Uid", "fixture")
		w := httptest.NewRecorder()
		s.proxy(w, r, path, root)
		if path == "" && w.Body.String() != "release" {
			t.Fatal("wrong client")
		}
		if path == "../invalid" && w.Code != 403 {
			t.Fatal("unexpected path")
		}
		if path == "api/status" {
			h := w.Header()
			if w.Body.String() != "data" || h.Get("Content-Type") != "application/octet-stream" || h.Get("Content-Security-Policy") == "" {
				t.Fatal(h)
			}
			for _, key := range []string{"Set-Cookie", "X-Accel-Redirect", "Service-Worker-Allowed"} {
				if h.Get(key) != "" {
					t.Fatal(key)
				}
			}
		}
	}
}

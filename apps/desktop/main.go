package main

import (
	"context"
	_ "embed"
	"encoding/json"
	"errors"
	"io"
	"io/fs"
	"log"
	"mime"
	"net"
	"net/http"
	"net/http/httputil"
	"net/url"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"syscall"
	"time"
)

//go:embed index.html
var page []byte

type card struct {
	Name              string
	Running, Disabled bool
}

// Check the kernel peer in addition to nginx replacing the claims.
func trusted(c net.Conn, uid uint32) bool {
	u, ok := c.(*net.UnixConn)
	if !ok {
		return false
	}
	raw, e := u.SyscallConn()
	if e != nil {
		return false
	}
	allowed := false
	e = raw.Control(func(fd uintptr) {
		cred, e := syscall.GetsockoptUcred(int(fd), syscall.SOL_SOCKET, syscall.SO_PEERCRED)
		allowed = e == nil && cred.Uid == uid
	})
	return e == nil && allowed
}

func (l *lab) toggle(profile string, off bool) error {
	old := l.disabled[profile]
	l.disabled[profile] = off
	data, _ := json.Marshal(l.disabled)
	file := l.state + "/disabled.json"
	err := os.WriteFile(file+".new", data, 0600)
	if err == nil {
		err = os.Rename(file+".new", file)
	}
	if err != nil {
		l.disabled[profile] = old
		return err
	}
	if off {
		for id, s := range l.sessions {
			if s.profile == profile {
				err = errors.Join(err, l.stop(id))
			}
		}
	}
	return err
}

func deny(w http.ResponseWriter) { http.Error(w, "Access denied", 403) }

func (l *lab) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "private, no-store")
	uid := r.Header.Get("X-Desktop-Uid")
	admin := r.Header.Get("X-Desktop-Admin") == "1"
	origin := r.Header.Get("Origin")
	if uid == "" || r.Header.Get("X-Desktop-Grant") != "1" || !strings.HasPrefix(r.URL.Path, "/desktop/") ||
		(origin != "" || (r.Method != "GET" && r.Method != "HEAD") || r.Header.Get("Upgrade") != "") && origin != "https://"+r.Host {
		deny(w)
		return
	}
	route := strings.TrimPrefix(r.URL.Path, "/desktop/")
	if route == "lease.js" && r.Method == "GET" {
		w.Header().Set("Content-Type", "text/javascript")
		io.WriteString(w, `if(location.pathname.startsWith("/desktop/open/")){
   setInterval(()=>fetch("./_grant",{cache:"no-store",redirect:"error"}).then(r=>{
    if(r.status!==204)location.replace("/desktop/");
   }).catch(()=>{}),60000);
  }`)
		return
	}
	if route == "" && r.Method == "GET" {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Write(page)
		return
	}
	if route == "status" && r.Method == "GET" {
		l.Lock()
		defer l.Unlock()
		cards := []card{}
		for _, p := range profiles {
			if admin || !strings.HasSuffix(p, "-admin") {
				s := l.sessions[key(uid, p)]
				cards = append(cards, card{p, s != nil && !s.starting, l.disabled[p]})
			}
		}
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(map[string]any{"admin": admin, "cards": cards})
		return
	}
	action, rest, _ := strings.Cut(route, "/")
	profile, path, slash := strings.Cut(rest, "/")
	if !slices.Contains(profiles, profile) || strings.HasSuffix(profile, "-admin") && !admin {
		deny(w)
		return
	}
	id := key(uid, profile)
	if action == "open" && slash {
		l.Lock()
		s := l.sessions[id]
		if s == nil || s.starting || l.disabled[profile] {
			l.Unlock()
			deny(w)
			return
		}
		s.active.Add(1)
		l.Unlock()
		defer func() { s.last.Store(time.Now().Unix()); s.active.Add(-1) }()
		s.grant.Store(time.Now().Unix())
		if path == "_grant" {
			w.WriteHeader(204)
			return
		}
		if r.Header.Get("Upgrade") != "" {
			ctx, cancel := context.WithCancel(r.Context())
			defer cancel()
			go func() {
				ticker := time.NewTicker(time.Minute)
				defer ticker.Stop()
				for {
					select {
					case <-ctx.Done():
						return
					case <-ticker.C:
						if time.Since(time.Unix(s.grant.Load(), 0)) > 5*time.Minute {
							cancel()
							return
						}
					}
				}
			}()
			r = r.WithContext(ctx)
		}
		s.proxy(w, r, path, l.clients)
		return
	}
	if slash || r.Method != "POST" || r.Header.Get("X-Desktop-Action") != "1" {
		deny(w)
		return
	}
	l.Lock()
	defer l.Unlock()
	var err error
	switch {
	case action == "start" && !l.disabled[profile]:
		err = l.start(uid, profile)
	case action == "stop":
		err = l.stop(id)
	case admin && (action == "disable" || action == "enable"):
		err = l.toggle(profile, action == "disable")
	default:
		deny(w)
		return
	}
	if err != nil {
		log.Print(profile, " ", action, ": ", err)
		http.Error(w, "Could not complete the operation. Check capacity and service logs.", 503)
		return
	}
	w.WriteHeader(204)
}

func (s *session) proxy(w http.ResponseWriter, r *http.Request, path, clients string) {
	app := strings.TrimSuffix(s.profile, "-admin")
	// The guest owns the Xpra/Selkies server. Only release assets may
	// execute as browser code. A guest response is either data or a socket.
	guest := app != "guacamole"
	if guest && r.Header.Get("Upgrade") == "" && !strings.HasPrefix(path, "api/") {
		if path == "" {
			path = "index.html"
		}
		if !fs.ValidPath(path) || (r.Method != "GET" && r.Method != "HEAD") {
			deny(w)
			return
		}
		file, err := os.Open(filepath.Join(clients, app, path))
		if err != nil {
			http.NotFound(w, r)
			return
		}
		defer file.Close()
		info, err := file.Stat()
		if err != nil || !info.Mode().IsRegular() {
			http.NotFound(w, r)
			return
		}
		if strings.HasSuffix(path, ".html") && clientPolicy(w, file, app) != nil {
			deny(w)
			return
		}
		http.ServeContent(w, r, path, info.ModTime(), file)
		return
	}
	if app == "guacamole" && path == "api/tokens" && r.Method == "POST" {
		form := url.Values{"username": {"desktop"}, "password": {s.password}}.Encode()
		r.Body = io.NopCloser(strings.NewReader(form))
		r.ContentLength = int64(len(form))
		r.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	}
	proxy := httputil.ReverseProxy{
		Transport: s.transport,
		Rewrite: func(p *httputil.ProxyRequest) {
			p.Out.URL.Scheme = "http"
			p.Out.URL.Host = "localhost"
			p.Out.URL.Path = "/" + path
			p.Out.URL.RawPath = ""
			p.Out.Host = r.Host
			for _, h := range []string{"Cookie", "Authorization", "X-Desktop-Uid", "X-Desktop-Grant", "X-Desktop-Admin", "X-Desktop-Action"} {
				p.Out.Header.Del(h)
			}
			if app == "selkies" {
				p.Out.SetBasicAuth("desktop", s.password)
			}
		},
		ModifyResponse: func(resp *http.Response) error {
			if app == "guacamole" && path == "app.css" && resp.ContentLength == 0 {
				resp.Header.Set("Content-Type", "text/css")
			}
			if guest {
				headers := http.Header{}
				if resp.StatusCode == 101 {
					for _, h := range []string{"Connection", "Upgrade", "Sec-WebSocket-Accept", "Sec-WebSocket-Protocol"} {
						if v := resp.Header.Get(h); v != "" {
							headers.Set(h, v)
						}
					}
				} else {
					headers.Set("Content-Security-Policy", "sandbox; default-src 'none'")
					headers.Set("X-Content-Type-Options", "nosniff")
					media, _, _ := mime.ParseMediaType(resp.Header.Get("Content-Type"))
					switch media {
					case "application/json", "text/plain", "image/png", "image/jpeg", "image/webp", "video/webm", "video/mp4", "audio/ogg":
						headers.Set("Content-Type", media)
					default:
						headers.Set("Content-Type", "application/octet-stream")
					}
					for _, h := range []string{"Content-Disposition", "Content-Encoding", "Content-Length", "Content-Range"} {
						if v := resp.Header.Get(h); v != "" {
							headers.Set(h, v)
						}
					}
				}
				resp.Header = headers
				resp.Trailer = nil
			}
			for _, h := range []string{"Set-Cookie", "Cache-Control", "Clear-Site-Data", "Service-Worker-Allowed", "WWW-Authenticate", "X-Accel-Redirect", "Access-Control-Allow-Origin"} {
				resp.Header.Del(h)
			}
			return nil
		},
	}
	proxy.ServeHTTP(w, r)
}

func (l *lab) init() error {
	data, err := os.ReadFile(l.state + "/disabled.json")
	if err == nil {
		if err = json.Unmarshal(data, &l.disabled); err != nil {
			return err
		}
	} else if !os.IsNotExist(err) {
		return err
	}
	ids, err := docker("", "ps", "-aq", "--filter", "label=arbor.lab="+l.label)
	if err != nil {
		return err
	}
	if ids != "" {
		if _, err = docker("", append([]string{"rm", "-fv"}, strings.Fields(ids)...)...); err != nil {
			return err
		}
	}
	if err = os.RemoveAll(l.runtime); err != nil {
		return err
	}
	return os.MkdirAll(l.runtime, 0700)
}

type peerKey struct{}

func (l *lab) serve(path string, peer uint32) error {
	if err := l.init(); err != nil {
		return err
	}
	os.Remove(path)
	listener, err := net.Listen("unix", path)
	if err != nil {
		return err
	}
	defer listener.Close()
	if err = os.Chmod(path, 0666); err != nil {
		return err
	}
	go l.reap()
	srv := http.Server{ReadHeaderTimeout: 10 * time.Second, IdleTimeout: 60 * time.Second,
		ConnContext: func(ctx context.Context, c net.Conn) context.Context {
			level := "unknown"
			if trusted(c, peer) {
				level = "nginx"
			} else if trusted(c, uint32(os.Getuid())) {
				level = "operator"
			}
			return context.WithValue(ctx, peerKey{}, level)
		},
		Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if r.Context().Value(peerKey{}) == "operator" {
				if r.URL.Path == "/ready" && r.Method == "GET" {
					w.WriteHeader(204)
					return
				}
				if r.URL.Path == "/drain" && r.Method == "POST" {
					l.Lock()
					defer l.Unlock()
					if len(l.sessions) > 0 {
						http.Error(w, "active desktops", 409)
						return
					}
					l.draining = true
					w.WriteHeader(204)
					return
				}
			}
			if r.Context().Value(peerKey{}) != "nginx" {
				deny(w)
				return
			}
			l.ServeHTTP(w, r)
		})}
	return srv.Serve(listener)
}

func main() {
	if len(os.Args) >= 3 && os.Args[1] == "relay" {
		sidecar(os.Args[2], len(os.Args) == 4 && os.Args[3] == "admin")
		return
	}
	if len(os.Args) != 3 || os.Getuid() != 1000 || os.Getenv("XDG_RUNTIME_DIR") != "/run/user/1000" {
		log.Fatal("run via arbor-app")
	}
	state := filepath.Join(os.Getenv("HOME"), ".local/state/arbor-desktop")
	exe, err := os.Executable()
	if err != nil {
		log.Fatal(err)
	}
	l := lab{clients: filepath.Join(filepath.Dir(exe), "clients"), sessions: map[string]*session{}, disabled: map[string]bool{}, runtime: "/run/user/1000/arbor-desktop", state: state, desktop: os.Args[1], relay: os.Args[2], label: "r640"}
	log.Fatal(l.serve("/var/lib/arbor-nginx/desktop.sock", 60))
}

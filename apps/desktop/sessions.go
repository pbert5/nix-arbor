package main

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	_ "embed"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

//go:embed images/selkies
var selkies string

//go:embed images/guacd
var guacd string

//go:embed images/guac
var guac string
var profiles = []string{"xpra", "selkies", "guacamole", "xpra-admin", "selkies-admin", "guacamole-admin"}

type session struct {
	profile, dir, password string
	starting, cancelled    bool
	grant                  atomic.Int64
	transport              *http.Transport
	ssh                    net.Listener
	active, last           atomic.Int64
	ids                    []string
}
type lab struct {
	sync.Mutex
	draining                              bool
	clients                               string
	sessions                              map[string]*session
	disabled                              map[string]bool
	state, runtime, desktop, relay, label string
}

func key(uid, profile string) string {
	return fmt.Sprintf("%x", sha256.Sum256([]byte(uid+"\x00"+profile)))[:32]
}

func docker(secret string, args ...string) (string, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, "docker", args...)
	cmd.Env = append(os.Environ(), "DESKTOP_SECRET="+secret, "SELKIES_BASIC_AUTH_PASSWORD="+secret)
	cmd.Stderr = os.Stderr
	out, err := cmd.Output()
	return strings.TrimSpace(string(out)), err
}

func (l *lab) stop(id string) error {
	s := l.sessions[id]
	if s == nil {
		return nil
	}
	if s.starting {
		s.cancelled = true
		return nil
	}
	if s.ssh != nil {
		s.ssh.Close()
	}
	s.transport.CloseIdleConnections()
	ids, err := docker("", "ps", "-aq", "--no-trunc", "--filter", "label=arbor.desktop="+l.label+"-"+id)
	if err != nil {
		return err
	}
	if ids != "" {
		if _, err = docker("", append([]string{"rm", "-fv"}, strings.Fields(ids)...)...); err != nil {
			return err
		}
	}
	delete(l.sessions, id)
	return os.RemoveAll(s.dir)
}

// Map one freshly generated credential to just this session's loopback VNC server.
// The official image copies the template into a temporary GUACAMOLE_HOME.
const bootstrap = `set -eu
export GUACAMOLE_HOME=$(mktemp -d)
cat >"$GUACAMOLE_HOME/user-mapping.xml" <<XML
<user-mapping><authorize username="desktop" password="$DESKTOP_SECRET">
<connection name="Desktop"><protocol>vnc</protocol>
<param name="hostname">127.0.0.1</param><param name="port">5900</param>
</connection></authorize></user-mapping>
XML
unset DESKTOP_SECRET
exec /opt/guacamole/bin/entrypoint.sh`

// All three admin clients mount one named volume per verified UID.
// Docker rm -v only removes anonymous volumes, so stop, reap and startup
// cleanup retain this home independently of the release and runtime paths.
func (l *lab) adminHome(uid string) string {
	return "arbor-desktop-" + l.label + "-home-" + key(uid, "admin-home")
}

// Called with the registry locked. Reserve a slot before doing slow I/O,
// and publish it only if it is still enabled when startup finishes.
func (l *lab) start(uid, profile string) (err error) {
	id := key(uid, profile)
	if l.draining {
		return errors.New("maintenance")
	}
	if existing := l.sessions[id]; existing != nil && existing.starting {
		return errors.New("already starting")
	}
	if l.sessions[id] != nil {
		return nil
	}
	if len(l.sessions) >= 12 {
		return errors.New("capacity reached")
	}
	dir := filepath.Join(l.runtime, id)
	if err = os.Mkdir(dir, 0700); err != nil {
		return err
	}
	s := &session{profile: profile, dir: dir, password: rand.Text()}
	s.transport = &http.Transport{DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
		return (&net.Dialer{}).DialContext(ctx, "unix", dir+"/web")
	}, ResponseHeaderTimeout: 60 * time.Second}
	s.starting = true
	l.sessions[id] = s
	l.Unlock()
	defer func() {
		l.Lock()
		s.starting = false
		if s.cancelled || l.disabled[profile] {
			err = errors.New("cancelled")
		}
		if err != nil {
			if e := l.stop(id); e != nil {
				log.Print(e)
			}
		}
	}()
	run := func(network, cpus, memory string, args ...string) (string, error) {
		options := []string{"run", "-d", "--pull=never", "--init", "--label", "arbor.desktop=" + l.label + "-" + id,
			"--label", "arbor.lab=" + l.label, "--network", network, "--security-opt=no-new-privileges",
			"--cap-drop=ALL", "--cpus", cpus, "--memory", memory, "--memory-swap", memory,
			"--pids-limit=512", "--log-driver=local", "--log-opt=max-size=5m", "--log-opt=max-file=2"}
		cid, e := docker(s.password, append(options, args...)...)
		if e == nil {
			s.ids = append(s.ids, cid)
		}
		return cid, e
	}
	admin := strings.HasSuffix(profile, "-admin")
	cpus, mem := "2", "3g"
	if admin {
		cpus, mem = "6", "8g"
	}
	app := strings.TrimSuffix(profile, "-admin")
	home, tmp := "/home/desktop", "/tmp:size=1g,mode=1777"
	if app == "selkies" {
		home, tmp = "/home/ubuntu", tmp+",exec"
	}
	args := []string{"--shm-size=1g", "--read-only", "--tmpfs", tmp}
	if admin {
		args = append(args, "--mount", "type=volume,src="+l.adminHome(uid)+",dst="+home)
	} else {
		args = append(args, "--tmpfs", home+":size=1g,uid=1000,gid=1000")
	}
	if app == "selkies" {
		image := selkies
		if admin {
			image = os.Getenv("ARBOR_SELKIES_ADMIN")
			if image == "" {
				return errors.New("missing persistent Selkies image")
			}
		}
		args = append(args, "-e", "SELKIES_ENABLE_HTTPS=false", "-e", "SELKIES_BASIC_AUTH_USER=desktop", "-e", "SELKIES_BASIC_AUTH_PASSWORD", "--entrypoint", "bash", image, "-ec", `cp -r /etc/service /tmp/service; sed "s@/etc/service@/tmp/service@g" /etc/container-entrypoint.sh > /tmp/init; exec bash /tmp/init`)
	} else {
		args = append(args, l.desktop, app)
	}
	cid, err := run("none", cpus, mem, args...)
	if err != nil {
		return err
	}
	ns := "container:" + cid
	relayArgs := []string{"--read-only", "--user", "1000:1000", "--mount", "type=bind,src=" + dir + ",dst=/ipc", l.relay, "relay"}
	mode := "web"
	if app == "guacamole" {
		mode = "vnc"
		gateway, e := run("none", "2", "1g", "--read-only", "--tmpfs", "/tmp:size=512m,exec", "-e", "DESKTOP_SECRET", "-e", "GUACD_HOSTNAME=127.0.0.1", "-e", "WEBAPP_CONTEXT=ROOT", guac, "bash", "-c", bootstrap)
		if e != nil {
			return e
		}
		webNS := "container:" + gateway
		if _, err = run(webNS, "1", "512m", "--read-only", "--tmpfs", "/tmp:size=64m", guacd); err != nil {
			return err
		}
		if _, err = run(webNS, "1", "96m", append(relayArgs, "guac")...); err != nil {
			return err
		}
	}
	relayArgs = append(relayArgs, mode)
	if admin {
		s.ssh, err = net.Listen("unix", dir+"/ssh")
		if err != nil {
			return err
		}
		go relay(s.ssh, "tcp4", "100.110.27.100:22")
		relayArgs = append(relayArgs, "admin")
	}
	if _, err = run(ns, "1", "96m", relayArgs...); err != nil {
		return err
	}
	client := http.Client{Transport: s.transport, Timeout: 2 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	for deadline := time.Now().Add(50 * time.Second); time.Now().Before(deadline); time.Sleep(500 * time.Millisecond) {
		req, _ := http.NewRequest("GET", "http://localhost/", nil)
		if app == "selkies" {
			req.SetBasicAuth("desktop", s.password)
		}
		if resp, e := client.Do(req); e == nil {
			io.Copy(io.Discard, resp.Body)
			resp.Body.Close()
			if resp.StatusCode == 200 {
				s.last.Store(time.Now().Unix())
				return nil
			}
		}
	}
	return errors.New("desktop readiness timeout")
}

func (l *lab) reap() {
	for range time.Tick(time.Minute) {
		l.reapOnce()
	}
}

func (l *lab) reapOnce() {
	l.Lock()
	defer l.Unlock()
	ids, err := docker("", "ps", "-q", "--no-trunc", "--filter", "label=arbor.lab="+l.label)
	if err == nil {
		for id, s := range l.sessions {
			if s.starting {
				continue
			}
			expired := s.active.Load() == 0 && time.Since(time.Unix(s.last.Load(), 0)) > time.Hour
			for _, cid := range s.ids {
				if !strings.Contains(ids, cid) {
					expired = true
				}
			}
			if expired || l.disabled[s.profile] {
				if e := l.stop(id); e != nil {
					log.Print(e)
				}
			}
		}
	}
}

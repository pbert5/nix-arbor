package main

import (
	"io"
	"log"
	"net"
	"time"
)

// Only the relay sees the session socket directory. No desktop has a host mount.
func relay(listener net.Listener, network, address string) {
	for {
		incoming, err := listener.Accept()
		if err != nil {
			return
		}
		go func() {
			defer incoming.Close()
			outgoing, err := net.DialTimeout(network, address, 5*time.Second)
			if err != nil {
				return
			}
			defer outgoing.Close()
			go func() { io.Copy(outgoing, incoming); outgoing.Close() }()
			io.Copy(incoming, outgoing)
		}()
	}
}

func sidecar(mode string, admin bool) {
	// Guacamole and guacd live in their own offline namespace. Only the
	// fixed VNC endpoint crosses into the guest's network namespace.
	if mode == "guac" {
		l, err := net.Listen("tcp4", "127.0.0.1:5900")
		if err != nil {
			log.Fatal(err)
		}
		go relay(l, "unix", "/ipc/vnc")
	}
	if admin {
		l, err := net.Listen("tcp4", "127.0.0.1:2222")
		if err != nil {
			log.Fatal(err)
		}
		go relay(l, "unix", "/ipc/ssh")
	}
	file, addr := "/ipc/web", "127.0.0.1:8080"
	if mode == "vnc" {
		file, addr = "/ipc/vnc", "127.0.0.1:5900"
	}
	l, err := net.Listen("unix", file)
	if err != nil {
		log.Fatal(err)
	}
	relay(l, "tcp4", addr)
}

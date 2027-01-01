package main

import (
	"crypto/sha256"
	"encoding/base64"
	"html"
	"io"
	"net/http"
	"regexp"
	"strings"
)

// Authorize inline code from the immutable release pages, including Xpra's
// toolbar buttons. Remote window content never contributes to this policy.
var scripts = regexp.MustCompile(`(?is)<script\b[^>]*>(.*?)</script>`)
var events = regexp.MustCompile(`(?i)\son[a-z]+="([^"]*)"`)

func clientPolicy(w http.ResponseWriter, file io.ReadSeeker, app string) error {
	data, err := io.ReadAll(file)
	if err != nil {
		return err
	}
	sources := []string{"script-src 'self' 'wasm-unsafe-eval' 'unsafe-hashes'"}
	// Selkies ships its playback and microphone AudioWorklets as data URLs.
	if app == "selkies" {
		sources = append(sources, "data:")
	}
	for _, pattern := range []*regexp.Regexp{scripts, events} {
		for _, m := range pattern.FindAllSubmatch(data, -1) {
			body := string(m[1])
			if pattern == events {
				body = html.UnescapeString(body)
			}
			if strings.TrimSpace(body) == "" {
				continue
			}
			digest := sha256.Sum256([]byte(body))
			sources = append(sources, "'sha256-"+base64.StdEncoding.EncodeToString(digest[:])+"'")
		}
	}
	w.Header().Set("Content-Security-Policy", strings.Join(sources, " ")+"; worker-src 'self' blob:; object-src 'none'; base-uri 'none'")
	_, err = file.Seek(0, io.SeekStart)
	return err
}

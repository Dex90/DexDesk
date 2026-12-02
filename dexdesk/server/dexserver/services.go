package main

import (
	"log"
	"net/http"
	"net/http/httputil"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"time"
)

// wsProxy inoltra le connessioni WebSocket di DexDesk a hbbs/hbbr sul mini PC.
func wsProxy(target string) http.Handler {
	u := &url.URL{Scheme: "http", Host: target}
	p := httputil.NewSingleHostReverseProxy(u)
	p.FlushInterval = -1
	orig := p.Director
	p.Director = func(r *http.Request) {
		orig(r)
		r.URL.Path = "/"
		r.Host = target
	}
	return p
}

func exeName(n string) string {
	if runtime.GOOS == "windows" {
		return n + ".exe"
	}
	return n
}

// keepRunning avvia un programma e lo riavvia se si chiude.
func keepRunning(dir, name string, args ...string) {
	path := filepath.Join(dir, exeName(name))
	if _, err := os.Stat(path); err != nil {
		log.Printf("manca %s: non lo avvio", path)
		return
	}
	go func() {
		for {
			cmd := exec.Command(path, args...)
			cmd.Dir = dir
			logf, _ := os.OpenFile(filepath.Join(dir, "logs", name+".log"), os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0644)
			if logf != nil {
				cmd.Stdout, cmd.Stderr = logf, logf
			}
			start := time.Now()
			log.Printf("avvio %s", name)
			err := cmd.Run()
			if logf != nil {
				logf.Close()
			}
			log.Printf("%s si è chiuso (%v), lo riavvio", name, err)
			if time.Since(start) < 10*time.Second {
				time.Sleep(10 * time.Second)
			} else {
				time.Sleep(2 * time.Second)
			}
		}
	}()
}

func startServices(dir string) {
	os.MkdirAll(filepath.Join(dir, "logs"), 0755)
	relay := "127.0.0.1:21117"
	if cfg.Domain != "" {
		relay = cfg.Domain + ":21117"
	}
	os.Setenv("RELAY", relay)
	keepRunning(dir, "hbbs", "-r", relay, "-k", "_")
	keepRunning(dir, "hbbr", "-k", "_")
	if _, err := os.Stat(filepath.Join(dir, "config.yml")); err == nil {
		keepRunning(dir, "cloudflared", "tunnel", "--no-autoupdate", "--config", filepath.Join(dir, "config.yml"), "run")
	}
}

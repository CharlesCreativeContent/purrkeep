// PurrKeep helper: run this on the computer that should receive backups, then scan the QR code
// with the PurrKeep app.
package main

import (
	"context"
	"crypto/tls"
	_ "embed"
	"encoding/base64"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"html/template"
	"io"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"time"

	"github.com/skip2/go-qrcode"
)

//go:embed page.html
var pageHTML string

func main() {
	home, _ := os.UserHomeDir()
	config, err := os.UserConfigDir()
	if err != nil {
		config = home
	}
	dir := flag.String("dir", filepath.Join(home, "Pictures", "PurrKeep"), "folder to save backups in")
	port := flag.Int("port", 7877, "port to listen on")
	configDir := flag.String("config", filepath.Join(config, "PurrKeep"), "folder for the helper's own settings")
	noBrowser := flag.Bool("no-browser", false, "print the pairing link instead of opening the QR page")
	app := flag.Bool("app", false, "used by the Mac app: report progress as JSON and stop when stdin closes")
	flag.Parse()

	if err := run(*dir, *configDir, *port, *noBrowser, *app); err != nil {
		fmt.Fprintln(os.Stderr, "\nPurrKeep helper stopped:", err)
		if runtime.GOOS == "windows" { // keep a double-clicked window open long enough to read
			fmt.Fprintln(os.Stderr, "Press Enter to close.")
			fmt.Scanln()
		}
		os.Exit(1)
	}
}

func run(dir, configDir string, port int, noBrowser, app bool) error {
	dir, err := filepath.Abs(dir)
	if err != nil {
		return err
	}
	ident, err := loadIdentity(configDir)
	if err != nil {
		return fmt.Errorf("loading settings: %w", err)
	}
	store, err := NewStore(dir)
	if err != nil {
		return fmt.Errorf("opening backup folder: %w", err)
	}
	listener, err := net.Listen("tcp", fmt.Sprintf(":%d", port))
	if err != nil {
		return fmt.Errorf("port %d is taken; is the helper already running? (%w)", port, err)
	}

	notify := func(Event) {}
	if app {
		var mu sync.Mutex
		out := json.NewEncoder(os.Stdout)
		notify = func(e Event) {
			mu.Lock()
			defer mu.Unlock()
			out.Encode(e)
		}
	}
	server := &http.Server{
		Handler:           NewAPI(store, ident.Token, notify),
		TLSConfig:         &tls.Config{Certificates: []tls.Certificate{ident.Cert}, MinVersion: tls.VersionTLS12},
		ReadHeaderTimeout: 15 * time.Second,
		IdleTimeout:       2 * time.Minute,
		ErrorLog:          log.New(quiet{}, "", 0), // failed handshakes from other devices are noise
	}
	failed := make(chan error, 1)
	go func() { failed <- server.ServeTLS(listener, "", "") }()

	link := func() string { return pairingLink(ident, port) }
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt)
	defer stop()
	if app {
		go func() {
			io.Copy(io.Discard, os.Stdin) // ends when the app quits, even if it crashed
			stop()
		}()
		go func() {
			// The link lists this computer's addresses, so it changes along with the network.
			for last := ""; ; time.Sleep(3 * time.Second) {
				if now := link(); now != last {
					notify(Event{Event: "ready", Link: now, Dir: dir})
					last = now
				}
			}
		}()
		return serve(ctx, server, failed)
	}

	fmt.Println("PurrKeep helper is running.")
	fmt.Println("Saving to:", dir)
	if noBrowser {
		fmt.Println("Pairing link:", link())
	} else {
		page, err := servePage(link, dir)
		if err != nil {
			return err
		}
		fmt.Println("Pair your iPhone at:", page)
		openBrowser(page)
	}
	fmt.Println("Leave this window open while backing up. Press Ctrl+C to stop.")
	return serve(ctx, server, failed)
}

func serve(ctx context.Context, server *http.Server, failed <-chan error) error {
	select {
	case err := <-failed:
		return err
	case <-ctx.Done():
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		return server.Shutdown(ctx)
	}
}

type quiet struct{}

func (quiet) Write(p []byte) (int, error) { return len(p), nil }

func pairingLink(ident *Identity, port int) string {
	name, _ := os.Hostname()
	short := strings.TrimSuffix(name, ".local")
	hosts := addresses()
	if short != "" && !strings.ContainsAny(short, ". ") {
		hosts = append(hosts, short+".local") // still works after the router hands out a new address
	}
	q := url.Values{
		"n": {short}, "h": {strings.Join(hosts, ",")}, "p": {fmt.Sprint(port)},
		"t": {ident.Token}, "f": {ident.Fingerprint},
	}
	// iOS doesn't decode "+" as a space.
	return "purrkeep://pair?" + strings.ReplaceAll(q.Encode(), "+", "%20")
}

// addresses lists the computer's private IPv4 addresses.
func addresses() []string {
	var out []string
	interfaces, _ := net.Interfaces()
	for _, i := range interfaces {
		if i.Flags&net.FlagUp == 0 || i.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, _ := i.Addrs()
		for _, a := range addrs {
			if n, ok := a.(*net.IPNet); ok && n.IP.To4() != nil && n.IP.IsPrivate() {
				out = append(out, n.IP.String())
			}
		}
	}
	return out
}

// servePage shows the QR code on a page only this computer can open. The code contains the access
// token, so the Host check stops websites from reading the page through DNS tricks.
func servePage(link func() string, dir string) (string, error) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return "", err
	}
	host := listener.Addr().String()
	page := template.Must(template.New("page").Parse(pageHTML))
	go http.Serve(listener, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Host != host || r.URL.Path != "/" {
			http.NotFound(w, r)
			return
		}
		png, err := qrcode.Encode(link(), qrcode.Medium, 640)
		if err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
		w.Header().Set("Cache-Control", "no-store")
		page.Execute(w, map[string]any{
			"QR":  template.URL("data:image/png;base64," + base64.StdEncoding.EncodeToString(png)),
			"Dir": dir,
		})
	}))
	return "http://" + host + "/", nil
}

func openBrowser(url string) {
	var cmd *exec.Cmd
	switch runtime.GOOS {
	case "darwin":
		cmd = exec.Command("open", url)
	case "windows":
		cmd = exec.Command("rundll32", "url.dll,FileProtocolHandler", url)
	default:
		cmd = exec.Command("xdg-open", url)
	}
	if err := cmd.Start(); err != nil && !errors.Is(err, exec.ErrNotFound) {
		log.Print(err)
	}
}

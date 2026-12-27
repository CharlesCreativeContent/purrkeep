package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"slices"
	"testing"
	"time"
)

type fixture struct {
	t    *testing.T
	root string
	api  http.Handler
	seen []Event
}

func setup(t *testing.T) *fixture {
	root := t.TempDir()
	s, err := NewStore(root)
	if err != nil {
		t.Fatal(err)
	}
	f := &fixture{t: t, root: root}
	f.api = NewAPI(s, "secret", func(e Event) { f.seen = append(f.seen, e) })
	return f
}

func (f *fixture) do(method, target string, body []byte) (int, map[string]any) {
	r := httptest.NewRequest(method, target, bytes.NewReader(body))
	r.Header.Set("Authorization", "Bearer secret")
	w := httptest.NewRecorder()
	f.api.ServeHTTP(w, r)
	var out map[string]any
	json.Unmarshal(w.Body.Bytes(), &out)
	return w.Code, out
}

func (f *fixture) begin(path string) string {
	f.t.Helper()
	code, out := f.do("POST", "/v1/uploads?modified=1000&path="+url.QueryEscape(path), nil)
	if code != 200 {
		f.t.Fatalf("begin %q: %d", path, code)
	}
	return out["id"].(string)
}

func sha(b string) string { s := sha256.Sum256([]byte(b)); return hex.EncodeToString(s[:]) }

func (f *fixture) put(path, body string) string {
	f.t.Helper()
	id := f.begin(path)
	half := len(body) / 2
	f.do("PUT", fmt.Sprintf("/v1/uploads/%s?offset=0", id), []byte(body[:half]))
	f.do("PUT", fmt.Sprintf("/v1/uploads/%s?offset=%d", id, half), []byte(body[half:]))
	code, out := f.do("POST", "/v1/uploads/"+id+"/finish?sha256="+sha(body), nil)
	if code != 200 || out["sha256"] != sha(body) {
		f.t.Fatalf("finish: %d %v", code, out)
	}
	return out["path"].(string)
}

func (f *fixture) noPartials() {
	f.t.Helper()
	if left, _ := os.ReadDir(filepath.Join(f.root, partialsName)); len(left) != 0 {
		f.t.Errorf("partials left behind: %v", left)
	}
}

func TestUpload(t *testing.T) {
	f := setup(t)
	if p := f.put("2026/a.jpg", "hello"); p != "2026/a.jpg" {
		t.Fatal(p)
	}
	full := filepath.Join(f.root, "2026", "a.jpg")
	if b, _ := os.ReadFile(full); string(b) != "hello" {
		t.Fatalf("%q", b)
	}
	if info, _ := os.Stat(full); !info.ModTime().Equal(time.Unix(1000, 0)) {
		t.Error("wrong date", info.ModTime())
	}
	if code, out := f.do("GET", "/v1/files?path=2026/a.jpg", nil); code != 200 || out["size"] != 5.0 {
		t.Error(code, out)
	}
	if code, _ := f.do("GET", "/v1/files?path=2026/b.jpg", nil); code != 404 {
		t.Error("missing file:", code)
	}
	f.noPartials()
}

func TestReportsProgress(t *testing.T) {
	f := setup(t)
	f.do("GET", "/v1/info", nil)
	f.put("a.jpg", "hello")
	want := []Event{{Event: "connected"}, {Event: "saved", Path: "a.jpg", Size: 5}}
	if !slices.Equal(f.seen, want) {
		t.Errorf("got %v", f.seen)
	}
}

func TestNeverOverwrites(t *testing.T) {
	f := setup(t)
	for _, c := range []struct{ body, want string }{{"one", "a.jpg"}, {"one", "a.jpg"}, {"two", "a-2.jpg"}, {"two", "a-2.jpg"}} {
		if got := f.put("a.jpg", c.body); got != c.want {
			t.Errorf("%s stored at %s, want %s", c.body, got, c.want)
		}
	}
	f.noPartials()
}

func TestRejectsBadUploads(t *testing.T) {
	f := setup(t)
	id := f.begin("a.jpg")
	if code, _ := f.do("PUT", "/v1/uploads/"+id+"?offset=5", []byte("x")); code != 409 {
		t.Error("gap accepted:", code)
	}
	f.do("PUT", "/v1/uploads/"+id+"?offset=0", []byte("x"))
	if code, _ := f.do("POST", "/v1/uploads/"+id+"/finish?sha256="+sha("y"), nil); code != 422 {
		t.Error("mismatch accepted:", code)
	}

	// Damage on disk after the bytes arrived intact.
	id = f.begin("a.jpg")
	f.do("PUT", "/v1/uploads/"+id+"?offset=0", []byte("good"))
	os.WriteFile(filepath.Join(f.root, partialsName, id), []byte("evil"), 0o644)
	if code, _ := f.do("POST", "/v1/uploads/"+id+"/finish?sha256="+sha("good"), nil); code != 422 {
		t.Error("corruption accepted:", code)
	}

	id = f.begin("a.jpg")
	if code, _ := f.do("DELETE", "/v1/uploads/"+id, nil); code != 200 {
		t.Error("cancel:", code)
	}
	if code, _ := f.do("GET", "/v1/files?path=a.jpg", nil); code != 404 {
		t.Error("a rejected upload is visible:", code)
	}
	f.noPartials()
}

func TestRejectsEscapingPaths(t *testing.T) {
	f := setup(t)
	for _, p := range []string{"", "../x", "a/../../x", "/etc/x", ".purrkeep-id", "a/.hidden", `a\..\x`, "C:x", "a//b"} {
		if code, _ := f.do("POST", "/v1/uploads?path="+url.QueryEscape(p), nil); code != 400 {
			t.Errorf("%q: %d", p, code)
		}
	}
}

func TestLostFolderIsNotAMissingFile(t *testing.T) {
	f := setup(t)
	os.RemoveAll(f.root)
	if code, _ := f.do("GET", "/v1/files?path=a.jpg", nil); code != 500 {
		t.Error(code)
	}
}

func TestNeedsToken(t *testing.T) {
	f := setup(t)
	for _, auth := range []string{"", "Bearer nope", "secret"} {
		r := httptest.NewRequest("GET", "/v1/info", nil)
		r.Header.Set("Authorization", auth)
		w := httptest.NewRecorder()
		f.api.ServeHTTP(w, r)
		if w.Code != 401 {
			t.Errorf("%q: %d", auth, w.Code)
		}
	}
}

func TestIdentityPersists(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "cfg")
	a, err := loadIdentity(dir)
	if err != nil {
		t.Fatal(err)
	}
	b, err := loadIdentity(dir)
	if err != nil {
		t.Fatal(err)
	}
	if a.Token != b.Token || a.Fingerprint != b.Fingerprint || len(a.Token) < 32 {
		t.Error("identity changed", a.Token, b.Token)
	}
}

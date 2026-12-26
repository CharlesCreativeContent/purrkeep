package main

import (
	"crypto/subtle"
	"encoding/json"
	"errors"
	"io/fs"
	"net/http"
	"strconv"
	"time"
)

const maxChunk = 64 << 20

// Event tells the Mac app what's going on, one JSON object per line.
type Event struct {
	Event string `json:"event"` // "ready", "connected" or "saved"
	Link  string `json:"link,omitempty"`
	Dir   string `json:"dir,omitempty"`
	Path  string `json:"path,omitempty"`
	Size  int64  `json:"size,omitempty"`
}

func NewAPI(s *Store, token string, notify func(Event)) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/info", func(w http.ResponseWriter, r *http.Request) {
		notify(Event{Event: "connected"})
		info := map[string]any{"id": s.ID}
		if free, err := freeBytes(s.root); err == nil {
			info["freeBytes"] = free
		}
		reply(w, info, nil)
	})
	mux.HandleFunc("GET /v1/files", func(w http.ResponseWriter, r *http.Request) {
		size, err := s.Stat(r.URL.Query().Get("path"))
		reply(w, map[string]any{"size": size}, err)
	})
	mux.HandleFunc("POST /v1/uploads", func(w http.ResponseWriter, r *http.Request) {
		var modified time.Time
		if t, err := strconv.ParseInt(r.URL.Query().Get("modified"), 10, 64); err == nil {
			modified = time.Unix(t, 0)
		}
		id, err := s.Begin(r.URL.Query().Get("path"), modified)
		reply(w, map[string]any{"id": id}, err)
	})
	mux.HandleFunc("PUT /v1/uploads/{id}", func(w http.ResponseWriter, r *http.Request) {
		offset, err := strconv.ParseInt(r.URL.Query().Get("offset"), 10, 64)
		if err != nil {
			err = errOffset
		} else {
			err = s.Append(r.PathValue("id"), offset, http.MaxBytesReader(w, r.Body, maxChunk))
		}
		reply(w, struct{}{}, err)
	})
	mux.HandleFunc("POST /v1/uploads/{id}/finish", func(w http.ResponseWriter, r *http.Request) {
		file, err := s.Finish(r.PathValue("id"), r.URL.Query().Get("sha256"))
		if err == nil {
			notify(Event{Event: "saved", Path: file.Path, Size: file.Size})
		}
		reply(w, file, err)
	})
	mux.HandleFunc("DELETE /v1/uploads/{id}", func(w http.ResponseWriter, r *http.Request) {
		reply(w, struct{}{}, s.Cancel(r.PathValue("id")))
	})

	want := []byte("Bearer " + token)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if subtle.ConstantTimeCompare([]byte(r.Header.Get("Authorization")), want) != 1 {
			http.Error(w, "not paired", http.StatusUnauthorized)
			return
		}
		mux.ServeHTTP(w, r)
	})
}

func reply(w http.ResponseWriter, value any, err error) {
	if err == nil {
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(value)
		return
	}
	status := http.StatusInternalServerError
	switch {
	case errors.Is(err, errBadPath):
		status = http.StatusBadRequest
	case errors.Is(err, fs.ErrNotExist):
		status = http.StatusNotFound
	case errors.Is(err, errNoUpload):
		status = http.StatusGone
	case errors.Is(err, errOffset):
		status = http.StatusConflict
	case errors.Is(err, errMismatch):
		status = http.StatusUnprocessableEntity
	case isFull(err):
		status = http.StatusInsufficientStorage
	case isTooLarge(err):
		status = http.StatusRequestEntityTooLarge
	}
	http.Error(w, err.Error(), status)
}

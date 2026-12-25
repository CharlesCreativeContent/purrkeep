package main

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"hash"
	"io"
	"io/fs"
	"os"
	"path"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

var (
	errBadPath  = errors.New("bad path")
	errNoUpload = errors.New("no such upload")
	errOffset   = errors.New("wrong offset")
	errMismatch = errors.New("the copy doesn't match the original")
)

const partialsName = ".purrkeep-partial"

// Store writes uploads into a folder. A file only appears under its real name once it has been
// flushed, read back and checked against the phone's checksum, and existing files are never replaced.
type Store struct {
	ID   string
	root string

	mu      sync.Mutex
	uploads map[string]*upload
	placing sync.Mutex
}

type upload struct {
	mu       sync.Mutex
	file     *os.File
	path     string
	modified time.Time
	size     int64
	hash     hash.Hash
}

type File struct {
	Path   string `json:"path"`
	Size   int64  `json:"size"`
	SHA256 string `json:"sha256"`
}

func NewStore(root string) (*Store, error) {
	partials := filepath.Join(root, partialsName)
	if err := os.RemoveAll(partials); err != nil { // left over from an interrupted backup
		return nil, err
	}
	if err := os.MkdirAll(partials, 0o755); err != nil {
		return nil, err
	}
	idFile := filepath.Join(root, ".purrkeep-id")
	id, err := os.ReadFile(idFile)
	if errors.Is(err, fs.ErrNotExist) {
		id = []byte(rand.Text())
		err = os.WriteFile(idFile, id, 0o644)
	}
	if err != nil {
		return nil, err
	}
	return &Store{ID: string(id), root: root, uploads: map[string]*upload{}}, nil
}

// resolve turns a path from the phone into one on disk, refusing anything outside the folder,
// hidden, or special on Windows.
func (s *Store) resolve(p string) (string, error) {
	if p == "" || path.Clean(p) != p || strings.ContainsAny(p, `\:`) || !filepath.IsLocal(filepath.FromSlash(p)) {
		return "", errBadPath
	}
	for _, part := range strings.Split(p, "/") {
		if strings.HasPrefix(part, ".") {
			return "", errBadPath
		}
	}
	return filepath.Join(s.root, filepath.FromSlash(p)), nil
}

func (s *Store) Stat(p string) (int64, error) {
	full, err := s.resolve(p)
	if err != nil {
		return 0, err
	}
	// If the whole folder is gone (say, an unplugged drive), that isn't the same as a missing file.
	if _, err := os.Stat(filepath.Join(s.root, partialsName)); err != nil {
		return 0, fmt.Errorf("the backup folder is not available: %v", err)
	}
	info, err := os.Stat(full)
	if err != nil {
		return 0, err
	}
	if !info.Mode().IsRegular() {
		return 0, errBadPath
	}
	return info.Size(), nil
}

func (s *Store) Begin(p string, modified time.Time) (string, error) {
	if _, err := s.resolve(p); err != nil {
		return "", err
	}
	id := rand.Text()
	f, err := os.OpenFile(filepath.Join(s.root, partialsName, id), os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o644)
	if err != nil {
		return "", err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.uploads[id] = &upload{file: f, path: p, modified: modified, hash: sha256.New()}
	return id, nil
}

func (s *Store) Append(id string, offset int64, body io.Reader) error {
	s.mu.Lock()
	u := s.uploads[id]
	s.mu.Unlock()
	if u == nil {
		return errNoUpload
	}
	u.mu.Lock()
	defer u.mu.Unlock()
	if offset != u.size {
		return errOffset
	}
	n, err := io.Copy(io.MultiWriter(u.file, u.hash), body)
	u.size += n
	return err
}

func (s *Store) take(id string) (*upload, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	u := s.uploads[id]
	if u == nil {
		return nil, errNoUpload
	}
	delete(s.uploads, id)
	return u, nil
}

func (s *Store) Cancel(id string) error {
	u, err := s.take(id)
	if err != nil {
		return err
	}
	u.mu.Lock()
	defer u.mu.Unlock()
	u.file.Close()
	return os.Remove(u.file.Name())
}

func (s *Store) Finish(id, wantSHA string) (*File, error) {
	u, err := s.take(id)
	if err != nil {
		return nil, err
	}
	u.mu.Lock()
	defer u.mu.Unlock()
	partial := u.file.Name()
	defer os.Remove(partial) // does nothing once the file has moved into place
	err = u.file.Sync()
	if closeErr := u.file.Close(); err == nil {
		err = closeErr
	}
	if err != nil {
		return nil, err
	}
	sum := hex.EncodeToString(u.hash.Sum(nil))
	onDisk, err := hashFile(partial)
	if err != nil {
		return nil, err
	}
	if u.size == 0 || sum != wantSHA || onDisk != wantSHA {
		return nil, errMismatch
	}

	s.placing.Lock()
	defer s.placing.Unlock()
	for n := 1; ; n++ {
		p := numbered(u.path, n)
		target, err := s.resolve(p)
		if err != nil {
			return nil, err
		}
		result := &File{Path: p, Size: u.size, SHA256: sum}
		if info, err := os.Lstat(target); err == nil {
			if info.Mode().IsRegular() && info.Size() == u.size {
				if have, err := hashFile(target); err != nil {
					return nil, err
				} else if have == sum {
					return result, nil // already backed up earlier
				}
			}
			continue
		} else if !errors.Is(err, fs.ErrNotExist) {
			return nil, err
		}
		if err := os.MkdirAll(filepath.Dir(target), 0o755); err != nil {
			return nil, err
		}
		if err := os.Rename(partial, target); err != nil {
			return nil, err
		}
		if !u.modified.IsZero() {
			os.Chtimes(target, u.modified, u.modified)
		}
		return result, nil
	}
}

func numbered(p string, n int) string {
	if n == 1 {
		return p
	}
	ext := path.Ext(p)
	return fmt.Sprintf("%s-%d%s", strings.TrimSuffix(p, ext), n, ext)
}

func hashFile(name string) (string, error) {
	f, err := os.Open(name)
	if err != nil {
		return "", err
	}
	defer f.Close()
	h := sha256.New()
	if _, err := io.Copy(h, f); err != nil {
		return "", err
	}
	return hex.EncodeToString(h.Sum(nil)), nil
}

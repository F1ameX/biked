package main

import (
	"biked/backend/shared"
	"bytes"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"
)

func mediaRoutes(mux *http.ServeMux) {
	for _, method := range []string{"GET", "PUT"} {
		mux.HandleFunc(method+" /objects/{id}", object)
	}
}
func object(w http.ResponseWriter, r *http.Request) {
	g, ok := shared.CheckGrant(r.PathValue("id"), r.Method, r.URL.Query().Get("grant"))
	if !ok {
		fail(w, 403, "INVALID_GRANT")
		return
	}
	root := shared.Env("MEDIA_ROOT", "./.media")
	path := filepath.Join(root, g.ID)
	if r.Method == "GET" {
		f, e := os.Open(path)
		if e != nil {
			fail(w, 404, "MEDIA_NOT_FOUND")
			return
		}
		defer f.Close()
		w.Header().Set("Content-Type", g.MIME)
		w.Header().Set("Cache-Control", "private, no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		http.ServeContent(w, r, g.ID, time.Time{}, f)
		return
	}
	if r.Header.Get("Content-Type") != g.MIME || r.ContentLength != g.Size {
		fail(w, 422, "MEDIA_MISMATCH")
		return
	}
	if e := os.MkdirAll(root, 0700); e != nil {
		fail(w, 503, "STORAGE_UNAVAILABLE")
		return
	}
	f, e := os.CreateTemp(root, ".upload-*")
	if e != nil {
		fail(w, 503, "STORAGE_UNAVAILABLE")
		return
	}
	defer os.Remove(f.Name())
	defer f.Close()
	head := make([]byte, min(g.Size, 512))
	if _, e = io.ReadFull(r.Body, head); e != nil || !matches(g.MIME, head) {
		fail(w, 415, "INVALID_MEDIA")
		return
	}
	n, e := io.Copy(f, io.MultiReader(bytes.NewReader(head), io.LimitReader(r.Body, g.Size-int64(len(head))+1)))
	if e != nil || n != g.Size {
		fail(w, 422, "MEDIA_MISMATCH")
		return
	}
	if e = f.Sync(); e != nil {
		fail(w, 503, "STORAGE_UNAVAILABLE")
		return
	}
	if e = f.Close(); e != nil {
		fail(w, 503, "STORAGE_UNAVAILABLE")
		return
	}
	// Linking publishes only a complete file and prevents a reused grant from replacing it.
	if e = os.Link(f.Name(), path); e != nil {
		if os.IsExist(e) {
			fail(w, 409, "ALREADY_UPLOADED")
		} else {
			fail(w, 503, "STORAGE_UNAVAILABLE")
		}
		return
	}
	w.WriteHeader(204)
}
func matches(mime string, buf []byte) bool {
	if strings.HasPrefix(mime, "video/") {
		return len(buf) >= 12 && string(buf[4:8]) == "ftyp"
	}
	return http.DetectContentType(buf) == mime
}

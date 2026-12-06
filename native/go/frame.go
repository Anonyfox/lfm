package main

import (
	"encoding/binary"
	"encoding/json"
	"errors"
)

// A framed message (the same format as native/rust/src/util.rs): an 8-byte little-endian header
// length, a JSON header, then a blob area. Large payloads live in the blob area as raw bytes; the
// header names them as [offset, length] in fields ending in _blob.

type blob [2]uint64

type frame struct{ head, blobs []byte }

func parseFrame(b []byte) (frame, error) {
	if len(b) < 8 {
		return frame{}, errors.New("the request is shorter than its frame header")
	}
	n := binary.LittleEndian.Uint64(b[:8])
	if n > uint64(len(b)-8) {
		return frame{}, errors.New("the request's header runs past its end")
	}
	return frame{head: b[8 : 8+n], blobs: b[8+n:]}, nil
}

func (f frame) header(v any) error { return json.Unmarshal(f.head, v) }

func (f frame) blob(r blob) ([]byte, error) {
	off, n := r[0], r[1]
	if off > uint64(len(f.blobs)) || n > uint64(len(f.blobs))-off {
		return nil, errors.New("a blob runs past the request's end")
	}
	return f.blobs[off : off+n], nil
}

// The blob area of an answer, laid out before anything is copied: each blob gets its place by its
// length; header and blobs are then copied once, into the buffer that crosses to OCaml.
type writer struct {
	len   uint64
	parts [][]byte
}

func (w *writer) place(b []byte) blob {
	off := w.len
	w.len += uint64(len(b))
	w.parts = append(w.parts, b)
	return blob{off, uint64(len(b))}
}

// The frame's header bytes and its total length.
func (w *writer) header(header any) ([]byte, int, error) {
	h, err := json.Marshal(header)
	if err != nil {
		return nil, 0, err
	}
	return h, 8 + len(h) + int(w.len), nil
}

// Writes the frame into out, which holds exactly the total length.
func (w *writer) into(out []byte, h []byte) {
	binary.LittleEndian.PutUint64(out, uint64(len(h)))
	n := 8 + copy(out[8:], h)
	for _, p := range w.parts {
		n += copy(out[n:], p)
	}
}

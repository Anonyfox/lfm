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

type writer struct{ blobs []byte }

func (w *writer) add(b []byte) blob {
	off := uint64(len(w.blobs))
	w.blobs = append(w.blobs, b...)
	return blob{off, uint64(len(b))}
}

func (w writer) finish(header any) ([]byte, error) {
	h, err := json.Marshal(header)
	if err != nil {
		return nil, err
	}
	out := make([]byte, 8, 8+len(h)+len(w.blobs))
	binary.LittleEndian.PutUint64(out, uint64(len(h)))
	out = append(out, h...)
	return append(out, w.blobs...), nil
}

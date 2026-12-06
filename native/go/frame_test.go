package main

import (
	"encoding/binary"
	"math"
	"testing"
)

func TestFrameRoundTrip(t *testing.T) {
	var w writer
	a := w.place([]byte("abc"))
	b := w.place([]byte("de"))
	h, total, err := w.header(map[string]blob{"a": a, "b": b})
	if err != nil {
		t.Fatal(err)
	}
	out := make([]byte, total)
	w.into(out, h)
	f, err := parseFrame(out)
	if err != nil {
		t.Fatal(err)
	}
	var got map[string]blob
	if err := f.header(&got); err != nil {
		t.Fatal(err)
	}
	for name, want := range map[string]string{"a": "abc", "b": "de"} {
		x, err := f.blob(got[name])
		if err != nil || string(x) != want {
			t.Fatalf("blob %s: %q, %v", name, x, err)
		}
	}
}

func TestFrameBoundsNeverOverflow(t *testing.T) {
	if _, err := parseFrame([]byte("short")); err == nil {
		t.Fatal("a frame shorter than its length was read")
	}
	huge := make([]byte, 10)
	binary.LittleEndian.PutUint64(huge, math.MaxUint64)
	if _, err := parseFrame(huge); err == nil {
		t.Fatal("a header past the end was read")
	}
	ok := append(binary.LittleEndian.AppendUint64(nil, 2), []byte("{}xy")...)
	f, err := parseFrame(ok)
	if err != nil {
		t.Fatal(err)
	}
	if x, err := f.blob(blob{1, 1}); err != nil || string(x) != "y" {
		t.Fatalf("blob: %q, %v", x, err)
	}
	for _, r := range []blob{{1, math.MaxUint64}, {math.MaxUint64, 1}, {2, 1}} {
		if _, err := f.blob(r); err == nil {
			t.Fatalf("blob %v past the end was read", r)
		}
	}
}

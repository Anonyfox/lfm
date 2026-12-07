package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"sync"
	"time"
	"unsafe"
)

// lfm check <url> (design section 7): files fetched as a browser's first request would get them,
// within the limits: at most 5 redirects, perFile bytes each, a timeout per file, 8 at a time.
// Nothing about the person running lfm is sent: the user agent is lfm's own.

type fetchRequest struct {
	URLs      []string `json:"urls"`
	PerFile   int64    `json:"per_file"`
	TimeoutMS int      `json:"timeout_ms"`
	UserAgent string   `json:"user_agent"`
}

type fetched struct {
	URL         string   `json:"url"`
	Final       string   `json:"final"`
	Status      int      `json:"status"`
	ContentType string   `json:"content_type"`
	Robots      []string `json:"robots"`
	BodyBlob    blob     `json:"body_blob"`
	Error       string   `json:"error,omitempty"`
	body        []byte
}

type fetchResponse struct {
	Files []fetched `json:"files"`
	Error string    `json:"error,omitempty"`
}

var errTooManyRedirects = errors.New("more than 5 redirects")

func fetchOne(client *http.Client, r fetchRequest, url string) fetched {
	out := fetched{URL: url, Robots: []string{}}
	ctx, cancel := context.WithTimeout(context.Background(), time.Duration(r.TimeoutMS)*time.Millisecond)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
	if err != nil {
		out.Error = err.Error()
		return out
	}
	req.Header.Set("User-Agent", r.UserAgent)
	req.Header.Set("Accept", "text/html,application/xhtml+xml,*/*;q=0.8")
	resp, err := client.Do(req)
	if err != nil {
		out.Error = err.Error()
		return out
	}
	defer resp.Body.Close()
	out.Final = resp.Request.URL.String()
	out.Status = resp.StatusCode
	out.ContentType = resp.Header.Get("Content-Type")
	out.Robots = append(out.Robots, resp.Header.Values("X-Robots-Tag")...)
	body, err := io.ReadAll(io.LimitReader(resp.Body, r.PerFile+1))
	if err != nil {
		out.Error = err.Error()
		return out
	}
	if int64(len(body)) > r.PerFile {
		out.Error = fmt.Sprintf("larger than the %d MiB lfm check reads per file", r.PerFile>>20)
		return out
	}
	out.body = body
	return out
}

func fetchAll(r fetchRequest) fetchResponse {
	if r.PerFile <= 0 {
		r.PerFile = 8 << 20
	}
	if r.TimeoutMS <= 0 {
		r.TimeoutMS = 15000
	}
	client := &http.Client{CheckRedirect: func(req *http.Request, via []*http.Request) error {
		if len(via) >= 5 {
			return errTooManyRedirects
		}
		req.Header.Set("User-Agent", r.UserAgent)
		return nil
	}}
	files := make([]fetched, len(r.URLs))
	var wg sync.WaitGroup
	slots := make(chan struct{}, 8)
	for i, u := range r.URLs {
		wg.Add(1)
		slots <- struct{}{}
		go func(i int, u string) {
			defer wg.Done()
			defer func() { <-slots }()
			defer func() {
				if p := recover(); p != nil {
					files[i] = fetched{URL: u, Robots: []string{}, Error: fmt.Sprintf("panic: %v", p)}
				}
			}()
			files[i] = fetchOne(client, r, u)
		}(i, u)
	}
	wg.Wait()
	return fetchResponse{Files: files}
}

//export lfm_fetch
func lfm_fetch(req *C.uchar, length C.size_t, outLen *C.size_t) (answer *C.uchar) {
	defer func() {
		if p := recover(); p != nil {
			answer = fetchReply(fetchResponse{Error: fmt.Sprintf("panic: %v", p)}, outLen)
		}
	}()
	f, err := parseFrame(unsafe.Slice((*byte)(unsafe.Pointer(req)), int(length)))
	if err != nil {
		return fetchReply(fetchResponse{Error: err.Error()}, outLen)
	}
	var r fetchRequest
	if err := f.header(&r); err != nil {
		return fetchReply(fetchResponse{Error: "bad request: " + err.Error()}, outLen)
	}
	return fetchReply(fetchAll(r), outLen)
}

func fetchReply(r fetchResponse, outLen *C.size_t) *C.uchar {
	w := writer{}
	for i := range r.Files {
		r.Files[i].BodyBlob = w.place(r.Files[i].body)
	}
	h, total, err := w.header(r)
	if err != nil {
		w = writer{}
		h, total, _ = w.header(fetchResponse{Error: "cannot encode the answer: " + err.Error()})
	}
	p := C.malloc(C.size_t(total))
	w.into(unsafe.Slice((*byte)(p), total), h)
	*outLen = C.size_t(total)
	return (*C.uchar)(p)
}

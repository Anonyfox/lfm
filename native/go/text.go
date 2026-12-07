package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"fmt"
	"regexp"
	"sync"
	"unsafe"

	"lfm.cash/native/aitext"
)

// The copy rules' text engines (design section 13), in Go for exact parity with what Go lfm
// shipped: its regular expressions are RE2, as the rules and the authors' copyBans were written
// and tested, and the AI-text estimate's models were fitted on Go's own measurements (its corpus
// is not available to refit them).

type scanRequest struct {
	Patterns []string `json:"patterns"`
	Texts    []string `json:"texts"`
}

type scanResponse struct {
	// Errors[i]: why pattern i does not compile ("" when it does).
	Errors []string `json:"errors"`
	// Matches[i][j]: start and end byte offsets of every match of pattern i in text j.
	Matches [][][][2]int `json:"matches"`
	Error   string       `json:"error,omitempty"`
}

var compiled sync.Map // pattern -> *regexp.Regexp, or error

func compile(p string) (*regexp.Regexp, error) {
	if v, ok := compiled.Load(p); ok {
		if re, ok := v.(*regexp.Regexp); ok {
			return re, nil
		}
		return nil, v.(error)
	}
	re, err := regexp.Compile(p)
	if err != nil {
		compiled.Store(p, err)
		return nil, err
	}
	compiled.Store(p, re)
	return re, nil
}

func scan(r scanRequest) scanResponse {
	out := scanResponse{Errors: make([]string, len(r.Patterns)), Matches: make([][][][2]int, len(r.Patterns))}
	var wg sync.WaitGroup
	for i, p := range r.Patterns {
		wg.Add(1)
		go func(i int, p string) {
			defer wg.Done()
			re, err := compile(p)
			if err != nil {
				out.Errors[i] = err.Error()
				return
			}
			per := make([][][2]int, len(r.Texts))
			for j, t := range r.Texts {
				for _, m := range re.FindAllStringIndex(t, -1) {
					per[j] = append(per[j], [2]int{m[0], m[1]})
				}
			}
			out.Matches[i] = per
		}(i, p)
	}
	wg.Wait()
	return out
}

type aiRequest struct {
	Texts []struct {
		Paragraphs []string `json:"paragraphs"`
		Lang       string   `json:"lang"`
		Passages   int      `json:"passages"`
	} `json:"texts"`
}

type aiResult struct {
	aitext.Result
	Passages []aitext.Passage `json:"passages"`
}

type aiResponse struct {
	Results []aiResult `json:"results"`
	Error   string     `json:"error,omitempty"`
}

func estimate(r aiRequest) aiResponse {
	out := aiResponse{Results: make([]aiResult, len(r.Texts))}
	var wg sync.WaitGroup
	for i, t := range r.Texts {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			res := aitext.Analyze(t.Paragraphs, t.Lang)
			var ps []aitext.Passage
			if res.Likely && t.Passages > 0 {
				ps = aitext.Passages(t.Paragraphs, t.Lang, t.Passages)
			}
			out.Results[i] = aiResult{res, ps}
		}(i)
	}
	wg.Wait()
	return out
}

func jsonCall[Req any, Resp any](req *C.uchar, length C.size_t, outLen *C.size_t, run func(Req) Resp, failed func(string) Resp) (answer *C.uchar) {
	defer func() {
		if p := recover(); p != nil {
			answer = headerReply(failed(fmt.Sprintf("panic: %v", p)), outLen)
		}
	}()
	f, err := parseFrame(unsafe.Slice((*byte)(unsafe.Pointer(req)), int(length)))
	if err != nil {
		return headerReply(failed(err.Error()), outLen)
	}
	var r Req
	if err := f.header(&r); err != nil {
		return headerReply(failed("bad request: "+err.Error()), outLen)
	}
	return headerReply(run(r), outLen)
}

func headerReply(r any, outLen *C.size_t) *C.uchar {
	w := writer{}
	h, total, err := w.header(r)
	if err != nil {
		w = writer{}
		h, total, _ = w.header(map[string]string{"error": "cannot encode the answer: " + err.Error()})
	}
	p := C.malloc(C.size_t(total))
	w.into(unsafe.Slice((*byte)(p), total), h)
	*outLen = C.size_t(total)
	return (*C.uchar)(p)
}

//export lfm_regex_scan
func lfm_regex_scan(req *C.uchar, length C.size_t, outLen *C.size_t) *C.uchar {
	return jsonCall(req, length, outLen, scan, func(e string) scanResponse { return scanResponse{Error: e} })
}

//export lfm_aitext
func lfm_aitext(req *C.uchar, length C.size_t, outLen *C.size_t) *C.uchar {
	return jsonCall(req, length, outLen, estimate, func(e string) aiResponse { return aiResponse{Error: e} })
}

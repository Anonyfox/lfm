// Package main is lfm's Go c-archive: esbuild (and later net/http) behind a C ABI (design section 10).
// Only one Go c-archive may live in a process, so every Go engine joins this one. Requests and responses
// cross as JSON; a response is owned by this side until lfm_go_free gives it back.
package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"encoding/json"
	"path/filepath"
	"regexp"
	"runtime"
	"unsafe"

	"github.com/evanw/esbuild/pkg/api"
)

//export lfm_go_version
func lfm_go_version() *C.char { return C.CString(runtime.Version() + " · esbuild " + esbuildVersion) }

const esbuildVersion = "0.28.0"

//export lfm_go_free
func lfm_go_free(p *C.char) { C.free(unsafe.Pointer(p)) }

type entry struct {
	ID     string `json:"id"`
	Path   string `json:"path"`   // the entry's real path: imports resolve from its folder
	Code   string `json:"code"`   // its rendered contents, served from memory
	Loader string `json:"loader"` // js | ts | tsx | jsx
}

type request struct {
	Entries   []entry `json:"entries"`
	Modules   []entry `json:"modules"` // served from memory like entries, but not entry points
	Minify    bool    `json:"minify"`
	Splitting bool    `json:"splitting"`
	Outdir    string  `json:"outdir"`
}

type message struct {
	Text   string `json:"text"`
	File   string `json:"file"`
	Line   int    `json:"line"`
	Column int    `json:"column"`
}

type output struct {
	Path string `json:"path"` // relative to outdir
	Code string `json:"code"`
}

type response struct {
	Outputs  []output            `json:"outputs"`
	Entries  map[string]string   `json:"entries"` // entry id -> output path
	Imports  map[string][]string `json:"imports"` // output path -> chunks it imports
	Errors   []message           `json:"errors"`
	Warnings []message           `json:"warnings"`
}

func messages(ms []api.Message) []message {
	out := []message{}
	for _, m := range ms {
		x := message{Text: m.Text}
		for _, n := range m.Notes {
			x.Text += " " + n.Text
		}
		if m.Location != nil {
			// esbuild reports files relative to the working folder; findings need the real path.
			f := m.Location.File
			if f != "" && !filepath.IsAbs(f) {
				if abs, err := filepath.Abs(f); err == nil {
					f = abs
				}
			}
			x.File, x.Line, x.Column = f, m.Location.Line, m.Location.Column+1
		}
		out = append(out, x)
	}
	return out
}

func loader(s string) api.Loader {
	switch s {
	case "ts":
		return api.LoaderTS
	case "tsx":
		return api.LoaderTSX
	case "jsx":
		return api.LoaderJSX
	}
	return api.LoaderJS
}

// Bundle every page's JS in one build: shared code becomes chunks emitted once (code splitting).
//
//export lfm_js_bundle
func lfm_js_bundle(req *C.char) *C.char {
	var r request
	resp := response{Entries: map[string]string{}, Imports: map[string][]string{}, Errors: []message{}, Warnings: []message{}}
	if err := json.Unmarshal([]byte(C.GoString(req)), &r); err != nil {
		resp.Errors = append(resp.Errors, message{Text: "bad request: " + err.Error()})
		return reply(resp)
	}
	byPath := map[string]entry{}
	paths := []string{}
	for _, e := range r.Entries {
		e.Path = filepath.Clean(e.Path)
		byPath[e.Path] = e
		paths = append(paths, e.Path)
	}
	served := []string{}
	for _, m := range r.Modules {
		m.Path = filepath.Clean(m.Path)
		byPath[m.Path] = m
		served = append(served, m.Path)
	}
	if len(paths) == 0 {
		return reply(resp)
	}
	quoted := ""
	for i, p := range append(append([]string{}, paths...), served...) {
		if i > 0 {
			quoted += "|"
		}
		quoted += regexp.QuoteMeta(p)
	}
	plugin := api.Plugin{
		Name: "lfm-rendered-entries",
		Setup: func(b api.PluginBuild) {
			// Entries need not exist on disk: they are resolved to themselves and served from memory.
			b.OnResolve(api.OnResolveOptions{Filter: "^(" + quoted + ")$"}, func(a api.OnResolveArgs) (api.OnResolveResult, error) {
				return api.OnResolveResult{Path: a.Path, Namespace: "file"}, nil
			})
			b.OnLoad(api.OnLoadOptions{Filter: "^(" + quoted + ")$"}, func(a api.OnLoadArgs) (api.OnLoadResult, error) {
				e := byPath[a.Path]
				dir := filepath.Dir(a.Path)
				return api.OnLoadResult{Contents: &e.Code, Loader: loader(e.Loader), ResolveDir: dir}, nil
			})
		},
	}
	res := api.Build(api.BuildOptions{
		EntryPoints:       paths,
		Bundle:            true,
		Splitting:         r.Splitting,
		Format:            api.FormatESModule,
		Platform:          api.PlatformBrowser,
		Target:            api.ES2020,
		Outdir:            filepath.Clean(r.Outdir),
		EntryNames:        "[name]-[hash]",
		ChunkNames:        "chunk-[hash]",
		Write:             false,
		Metafile:          true,
		MinifyWhitespace:  r.Minify,
		MinifyIdentifiers: r.Minify,
		MinifySyntax:      r.Minify,
		Plugins:           []api.Plugin{plugin},
		LogLevel:          api.LogLevelSilent,
	})
	resp.Errors = messages(res.Errors)
	resp.Warnings = messages(res.Warnings)
	if len(res.Errors) > 0 {
		return reply(resp)
	}
	for _, f := range res.OutputFiles {
		rel, _ := filepath.Rel(filepath.Clean(r.Outdir), f.Path)
		resp.Outputs = append(resp.Outputs, output{Path: rel, Code: string(f.Contents)})
	}
	var meta struct {
		Outputs map[string]struct {
			EntryPoint string `json:"entryPoint"`
			Imports    []struct {
				Path string `json:"path"`
				Kind string `json:"kind"`
			} `json:"imports"`
		} `json:"outputs"`
	}
	_ = json.Unmarshal([]byte(res.Metafile), &meta)
	// Metafile paths are relative to the working directory; make them relative to outdir.
	cwd, _ := filepath.Abs(".")
	rel := func(p string) string {
		abs := p
		if !filepath.IsAbs(p) {
			abs = filepath.Join(cwd, p)
		}
		r2, _ := filepath.Rel(filepath.Clean(r.Outdir), abs)
		return r2
	}
	for out, m := range meta.Outputs {
		o := rel(out)
		if m.EntryPoint != "" {
			ep := m.EntryPoint
			if !filepath.IsAbs(ep) {
				ep = filepath.Join(cwd, ep)
			}
			if e, ok := byPath[ep]; ok {
				resp.Entries[e.ID] = o
			}
		}
		for _, im := range m.Imports {
			if im.Kind == "import-statement" {
				resp.Imports[o] = append(resp.Imports[o], rel(im.Path))
			}
		}
	}
	return reply(resp)
}

func reply(r response) *C.char {
	b, err := json.Marshal(r)
	if err != nil {
		return C.CString(`{"errors":[{"text":"cannot encode the response"}]}`)
	}
	return C.CString(string(b))
}

func main() {}

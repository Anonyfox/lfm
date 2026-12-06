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
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"runtime/debug"
	"unsafe"

	"github.com/evanw/esbuild/pkg/api"
)

//export lfm_go_version
func lfm_go_version() *C.char {
	return C.CString(runtime.Version() + " · esbuild " + esbuildVersion())
}

// The version go.mod pins, read from the build itself so it never drifts from a constant.
func esbuildVersion() string {
	if info, ok := debug.ReadBuildInfo(); ok {
		for _, d := range info.Deps {
			if d.Path == "github.com/evanw/esbuild" {
				return d.Version[1:]
			}
		}
	}
	return "unknown"
}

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
	Error    string              `json:"error,omitempty"` // the engine itself failed
	Outputs  []output            `json:"outputs"`
	Entries  map[string]string   `json:"entries"` // entry id -> output path
	Imports  map[string][]string `json:"imports"` // output path -> chunks it imports
	Errors   []message           `json:"errors"`
	Warnings []message           `json:"warnings"`
}

func messages(cwd string, ms []api.Message) []message {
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
				f = filepath.Join(cwd, f)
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
func lfm_js_bundle(req *C.char) (answer *C.char) {
	// A panic never crosses into OCaml: it becomes the answer's error.
	defer func() {
		if p := recover(); p != nil {
			answer = reply(response{Error: fmt.Sprintf("panic: %v", p)})
		}
	}()
	var r request
	if err := json.Unmarshal([]byte(C.GoString(req)), &r); err != nil {
		return reply(response{Error: "bad request: " + err.Error()})
	}
	return reply(bundle(r))
}

func bundle(r request) response {
	resp := response{Outputs: []output{}, Entries: map[string]string{}, Imports: map[string][]string{}, Errors: []message{}, Warnings: []message{}}
	cwd, err := os.Getwd()
	if err != nil {
		resp.Error = "no working folder: " + err.Error()
		return resp
	}
	byPath := map[string]entry{}
	paths := []string{}
	for _, e := range r.Entries {
		e.Path = filepath.Clean(e.Path)
		byPath[e.Path] = e
		paths = append(paths, e.Path)
	}
	for _, m := range r.Modules {
		m.Path = filepath.Clean(m.Path)
		byPath[m.Path] = m
	}
	if len(paths) == 0 {
		return resp
	}
	// Rendered entries and modules need not exist on disk: they resolve to themselves and are served
	// from memory. One map lookup per path; anything else falls through to esbuild's own resolution.
	plugin := api.Plugin{
		Name: "lfm-rendered-entries",
		Setup: func(b api.PluginBuild) {
			b.OnResolve(api.OnResolveOptions{Filter: ".*"}, func(a api.OnResolveArgs) (api.OnResolveResult, error) {
				if _, ok := byPath[filepath.Clean(a.Path)]; ok && filepath.IsAbs(a.Path) {
					return api.OnResolveResult{Path: filepath.Clean(a.Path), Namespace: "file"}, nil
				}
				return api.OnResolveResult{}, nil
			})
			b.OnLoad(api.OnLoadOptions{Filter: ".*"}, func(a api.OnLoadArgs) (api.OnLoadResult, error) {
				e, ok := byPath[a.Path]
				if !ok {
					return api.OnLoadResult{}, nil
				}
				return api.OnLoadResult{Contents: &e.Code, Loader: loader(e.Loader), ResolveDir: filepath.Dir(a.Path)}, nil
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
		AbsWorkingDir:     cwd,
	})
	resp.Errors = messages(cwd, res.Errors)
	resp.Warnings = messages(cwd, res.Warnings)
	if len(res.Errors) > 0 {
		return resp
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
	if err := json.Unmarshal([]byte(res.Metafile), &meta); err != nil {
		resp.Error = "esbuild's metafile cannot be read: " + err.Error()
		return resp
	}
	// Metafile paths are relative to the working directory; make them relative to outdir.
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
	return resp
}

func reply(r response) *C.char {
	b, err := json.Marshal(r)
	if err != nil {
		return C.CString(`{"error":"cannot encode the response"}`)
	}
	return C.CString(string(b))
}

func main() {}

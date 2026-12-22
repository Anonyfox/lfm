// Package main is lfm's Go c-archive: esbuild behind a C ABI (design section 10).
// Only one Go c-archive may live in a process, so every Go engine joins this one. Requests and answers
// are framed messages passed with their length (see frame.go); an answer is malloc'd here (C.malloc) and
// the C side gives it back with free.
package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"maps"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"runtime/debug"
	"slices"
	"sort"
	"strconv"
	"strings"
	"sync"
	"unsafe"

	"github.com/evanw/esbuild/pkg/api"
)

// The Go runtime's version and esbuild's, one per line.
//
//export lfm_go_version
func lfm_go_version() *C.char {
	return C.CString(runtime.Version() + "\n" + esbuildVersion())
}

// The version go.mod pins, read from the build itself so it never drifts from a constant.
func esbuildVersion() string {
	if info, ok := debug.ReadBuildInfo(); ok {
		for _, d := range info.Deps {
			if d.Path == "github.com/evanw/esbuild" {
				return strings.TrimPrefix(d.Version, "v")
			}
		}
	}
	return "unknown"
}

type entry struct {
	ID       string `json:"id"`
	Path     string `json:"path"`      // the entry's real path: imports resolve from its folder
	CodeBlob blob   `json:"code_blob"` // its rendered contents, served from memory
	Loader   string `json:"loader"`    // js | ts | tsx | jsx
	code     string
}

type resource struct {
	Data    *blob
	Outside bool
	text    string
}

type request struct {
	Resources map[string]*resource
	Cwd       string
	Entries   []entry `json:"entries"`
	Modules   []entry `json:"modules"` // served from memory like entries, but not entry points
	Minify    bool    `json:"minify"`
	Splitting bool    `json:"splitting"`
	Outdir    string  `json:"outdir"`
	Root      string  `json:"root"` // no file outside it is read
	// Where the outputs are served ("/_assets/"), which an imported asset's URL starts with; "" puts
	// assets into the code as data: URLs.
	Public string `json:"public"`
}

// A problem, named as the Rust engines name it: file "" and line 0 when esbuild knows no location.
type message struct {
	Message string `json:"message"`
	File    string `json:"file"`
	Line    int    `json:"line"`
	Column  int    `json:"column"`
}

type output struct {
	Path     string `json:"path"` // relative to outdir
	CodeBlob blob   `json:"code_blob"`
	code     []byte
}

type response struct {
	Need     []string            `json:"need,omitempty"`
	Error    string              `json:"error,omitempty"` // the engine itself failed
	Outputs  []output            `json:"outputs"`
	Entries  map[string]string   `json:"entries"` // entry id -> output path
	Imports  map[string][]string `json:"imports"` // output path -> chunks it imports
	Inputs   []string            `json:"inputs"`  // resolved inputs, absolute: what a cached answer depends on
	Errors   []message           `json:"errors"`
	Warnings []message           `json:"warnings"`
}

func messages(cwd string, ms []api.Message) []message {
	out := []message{}
	for _, m := range ms {
		x := message{Message: m.Text}
		for _, n := range m.Notes {
			x.Message += " " + n.Text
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

// The files a script imports for their URL: images, fonts, media and documents.
var assetFile = regexp.MustCompile(`(?i)\.(avif|gif|ico|jpe?g|png|svg|webp|otf|ttf|woff2?|m4a|mp3|mp4|ogg|wav|webm|pdf|wasm)$`)

// An asset's name among the outputs: a URL-safe stem and the hash of its bytes.
func assetName(path, data string) string {
	ext := filepath.Ext(path)
	stem := strings.Trim(notSafe.ReplaceAllString(strings.ToLower(strings.TrimSuffix(filepath.Base(path), ext)), "-"), "-")
	if len(stem) > 40 {
		stem = stem[:40]
	}
	if stem == "" {
		stem = "file"
	}
	sum := sha256.Sum256([]byte(data))
	return fmt.Sprintf("%s-%x%s", stem, sum[:5], strings.ToLower(ext))
}

var notSafe = regexp.MustCompile(`[^a-z0-9]+`)

// Bundle every page's JS in one build: shared code becomes chunks emitted once (code splitting).
//
//export lfm_js_bundle
func lfm_js_bundle(req *C.uchar, length C.size_t, outLen *C.size_t) (answer *C.uchar) {
	// A panic never crosses into OCaml: it becomes the answer's error.
	defer func() {
		if p := recover(); p != nil {
			answer = reply(response{Error: fmt.Sprintf("panic: %v", p)}, outLen)
		}
	}()
	// The request is read in place: the C side keeps it alive until this call returns, every string
	// taken from it is copied, and its length is never narrowed to an int32.
	f, err := parseFrame(unsafe.Slice((*byte)(unsafe.Pointer(req)), int(length)))
	if err != nil {
		return reply(response{Error: err.Error()}, outLen)
	}
	var r request
	if err := f.header(&r); err != nil {
		return reply(response{Error: "bad request: " + err.Error()}, outLen)
	}
	for _, list := range [][]entry{r.Entries, r.Modules} {
		for i := range list {
			b, err := f.blob(list[i].CodeBlob)
			if err != nil {
				return reply(response{Error: err.Error()}, outLen)
			}
			list[i].code = string(b)
		}
	}
	for _, item := range r.Resources {
		if item.Data != nil {
			data, err := f.blob(*item.Data)
			if err != nil {
				return reply(response{Error: err.Error()}, outLen)
			}
			item.text = string(data)
		}
	}
	return reply(bundle(r), outLen)
}

func bundle(r request) response {
	resp := response{Outputs: []output{}, Entries: map[string]string{}, Imports: map[string][]string{}, Inputs: []string{}, Errors: []message{}, Warnings: []message{}}
	cwd := r.Cwd
	var guard sync.Mutex
	pending := map[string]bool{}
	assets := map[string]output{}
	lookup := func(path string) (string, bool) {
		if item, ok := r.Resources[path]; ok {
			return item.text, item.Data != nil
		}
		guard.Lock()
		pending[path] = true
		guard.Unlock()
		return "", false
	}
	byPath := map[string]entry{}
	paths := []string{}
	for _, e := range r.Entries {
		byPath[e.Path] = e
		paths = append(paths, e.Path)
	}
	for _, m := range r.Modules {
		byPath[m.Path] = m
	}
	if len(paths) == 0 {
		return resp
	}
	// Rendered entries and modules need not exist on disk: they resolve to themselves and are served
	// from memory. One map lookup per path; anything else falls through to esbuild's own resolution.
	const outside = "this import leads outside the site; keep scripts and packages inside it"
	escapes := func(p string) bool {
		rel, err := filepath.Rel(r.Root, p)
		return err != nil || rel == ".." || strings.HasPrefix(rel, "../")
	}
	plugin := api.Plugin{
		Name: "lfm-rendered-entries",
		Setup: func(b api.PluginBuild) {
			b.OnResolve(api.OnResolveOptions{Filter: ".*"}, func(a api.OnResolveArgs) (api.OnResolveResult, error) {
				if p := filepath.Clean(a.Path); filepath.IsAbs(a.Path) {
					// Rendered imports can name the same module through the
					// site's original spelling, e.g. /var vs /private/var.
					if _, ok := byPath[p]; !ok {
						if real, found := lookup("canonical:" + p); found {
							p = real
						}
					}
					if _, ok := byPath[p]; ok {
						return api.OnResolveResult{Path: p, Namespace: "file"}, nil
					}
				}
				// Ancestor directories are deliberately absent from the frame.
				// Reject explicit escapes before the resolver treats them as missing.
				p := a.Path
				if strings.HasPrefix(p, "../") || strings.HasPrefix(p, "./") {
					p = filepath.Join(a.ResolveDir, p)
				}
				if filepath.IsAbs(p) && escapes(p) {
					return api.OnResolveResult{Errors: []api.Message{{Text: outside}}}, nil
				}
				return api.OnResolveResult{}, nil
			})
			// The resolver supplies canonical paths. The frame also rejects
			// symlinks across the site boundary when loading the actual bytes.
			b.OnLoad(api.OnLoadOptions{Filter: ".*", Namespace: "file"}, func(a api.OnLoadArgs) (api.OnLoadResult, error) {
				if _, ok := byPath[a.Path]; ok {
					return api.OnLoadResult{}, nil
				}
				item := r.Resources[a.Path]
				if escapes(a.Path) || (item != nil && item.Outside) {
					return api.OnLoadResult{Errors: []api.Message{{
						Text: outside,
					}}}, nil
				}
				return api.OnLoadResult{}, nil
			})
			// CSS goes through lfm's own pipeline (page.css and component CSS): an import from JS
			// would bundle it unprocessed, or not at all.
			b.OnResolve(api.OnResolveOptions{Filter: `\.css$`}, func(a api.OnResolveArgs) (api.OnResolveResult, error) {
				return api.OnResolveResult{Errors: []api.Message{{
					Text: "CSS cannot be imported from JavaScript; put it in page.css or the component's CSS file.",
				}}}, nil
			})
			b.OnLoad(api.OnLoadOptions{Filter: ".*"}, func(a api.OnLoadArgs) (api.OnLoadResult, error) {
				e, ok := byPath[a.Path]
				if !ok && a.Namespace == "file" && assetFile.MatchString(a.Path) {
					data, found := lookup(a.Path)
					if !found {
						// Asked for: this build is run again with it, or esbuild says it is missing.
						return api.OnLoadResult{}, nil
					}
					if r.Public == "" {
						return api.OnLoadResult{Contents: &data, Loader: api.LoaderDataURL}, nil
					}
					name := assetName(a.Path, data)
					guard.Lock()
					assets[a.Path] = output{Path: name, code: []byte(data)}
					guard.Unlock()
					url, _ := json.Marshal(r.Public + name)
					code := "export default " + string(url)
					return api.OnLoadResult{Contents: &code, Loader: api.LoaderJS}, nil
				}
				if !ok {
					return api.OnLoadResult{}, nil
				}
				return api.OnLoadResult{Contents: &e.code, Loader: loader(e.Loader), ResolveDir: filepath.Dir(a.Path)}, nil
			})
		},
	}
	options := api.BuildOptions{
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
	}
	// The ordinary Go toolchain can still test the protocol without the
	// vendor patch. A bundle without the binding must fail closed.
	binder, ok := any(&options).(interface {
		LfmBind(func(string) (string, bool))
	})
	if !ok {
		return response{Error: "esbuild was built without the lfm filesystem binding"}
	}
	binder.LfmBind(lookup)
	res := api.Build(options)
	if len(pending) > 0 {
		for name := range pending {
			resp.Need = append(resp.Need, name)
		}
		sort.Strings(resp.Need)
		return resp
	}
	resp.Errors = messages(cwd, res.Errors)
	resp.Warnings = messages(cwd, res.Warnings)
	if len(res.Errors) > 0 {
		return resp
	}
	for _, f := range res.OutputFiles {
		// Rel answers "../x" for a path outside, without an error: both are checked.
		rel, err := filepath.Rel(filepath.Clean(r.Outdir), f.Path)
		if err != nil || rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) {
			resp.Error = "an output lies outside the output folder: " + f.Path
			return resp
		}
		resp.Outputs = append(resp.Outputs, output{Path: rel, code: f.Contents})
	}
	var meta struct {
		Inputs  map[string]struct{} `json:"inputs"`
		Outputs map[string]struct {
			EntryPoint string `json:"entryPoint"`
			Inputs     map[string]struct {
				BytesInOutput int `json:"bytesInOutput"`
			} `json:"inputs"`
			Imports    []struct {
				Path     string `json:"path"`
				Kind     string `json:"kind"`
				External bool   `json:"external"`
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
		// Both paths are absolute, so Rel cannot fail.
		r2, _ := filepath.Rel(filepath.Clean(r.Outdir), abs)
		return r2
	}
	// The files esbuild read from disk; rendered entries and modules came from memory.
	for in := range meta.Inputs {
		abs := in
		if !filepath.IsAbs(in) {
			abs = filepath.Join(cwd, in)
		}
		if _, ok := byPath[abs]; !ok {
			resp.Inputs = append(resp.Inputs, abs)
		}
	}
	sort.Strings(resp.Inputs)
	placed := map[string]output{}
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
		// The assets whose URLs its code holds; one that tree shaking dropped does not ship.
		for _, in := range slices.Sorted(maps.Keys(m.Inputs)) {
			used, abs := m.Inputs[in], in
			if !filepath.IsAbs(in) {
				abs = filepath.Join(cwd, in)
			}
			if a, ok := assets[abs]; ok && used.BytesInOutput > 0 {
				resp.Imports[o] = append(resp.Imports[o], a.Path)
				placed[a.Path] = a
			}
		}
		// Static and dynamic imports of other outputs: everything an entry can load must ship.
		for _, im := range m.Imports {
			if (im.Kind == "import-statement" || im.Kind == "dynamic-import") && !im.External {
				resp.Imports[o] = append(resp.Imports[o], rel(im.Path))
			}
		}
	}
	for _, name := range slices.Sorted(maps.Keys(placed)) {
		resp.Outputs = append(resp.Outputs, placed[name])
	}
	return resp
}

// The answer as one malloc'd buffer: code in the blob area, everything else in the header.
func reply(r response, outLen *C.size_t) *C.uchar {
	w := writer{}
	for i := range r.Outputs {
		r.Outputs[i].CodeBlob = w.place(r.Outputs[i].code)
	}
	h, total, err := w.header(r)
	if err != nil {
		w = writer{}
		h, total, _ = w.header(response{Error: "cannot encode the answer: " + err.Error()})
	}
	// Straight into C memory: the code is copied once on this side.
	// cgo's malloc never returns nil: it ends the process when memory is gone.
	p := C.malloc(C.size_t(total))
	w.into(unsafe.Slice((*byte)(p), total), h)
	*outLen = C.size_t(total)
	return (*C.uchar)(p)
}

// LFM_DOMAINS caps esbuild's parallelism as it caps lfm's own, so a measurement with fewer cores
// is one.
func init() {
	if n, err := strconv.Atoi(os.Getenv("LFM_DOMAINS")); err == nil && n >= 1 && n < runtime.NumCPU() {
		runtime.GOMAXPROCS(n)
	}
}

func main() {}

package cli

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"reflect"
	"regexp"
	"strings"
	"testing"
	"time"

	"github.com/Anonyfox/lfm/internal/check"
	"github.com/Anonyfox/lfm/internal/compile"
	"github.com/Anonyfox/lfm/internal/golden"
	"github.com/Anonyfox/lfm/internal/release"
	"github.com/Anonyfox/lfm/internal/scaffold"
)

const checkHTML = `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>Woodland field notes</title><meta name="description" content="Notes on trees and paths."><link rel="canonical" href="https://example.org/"></head><body><main><h1>Woodland field notes</h1><p>Keep track of the trees and paths you find on your walks.</p></main></body></html>`

func TestCheckCLI(t *testing.T) {
	dir := t.TempDir()
	if _, err := scaffold.Create(dir); err != nil {
		t.Fatal(err)
	}
	if code, out, errs := run(t, "compile", dir); code != 0 {
		t.Fatalf("compile: %s %s", out, errs)
	}
	for _, arg := range []string{filepath.Join(dir, "output"), filepath.Join(dir, "output", "index.html")} {
		if code, out, errs := run(t, "check", arg, "--json"); code != 0 {
			t.Fatalf("clean check %d: %s %s", code, out, errs)
		}
	}
	for _, args := range [][]string{{"check"}, {"check", "a", "b"}, {"check", "ftp://x"}, {"check", "file:///x.html"}, {"check", dir}, {"check", "--unknown"}} {
		code, _, errs := run(t, args...)
		if code != 2 {
			t.Fatalf("%v exit %d: %s", args, code, errs)
		}
	}
	if code, _, errs := run(t, "check", dir); code != 2 || !strings.Contains(errs, "lfm compile") {
		t.Fatal(code, errs)
	}
	missing := filepath.Join(t.TempDir(), "missing.html")
	if code, out, _ := run(t, "check", missing, "--json"); code != 1 || !strings.Contains(out, `"error"`) || !strings.Contains(out, `"next"`) {
		t.Fatal(code, out)
	}
	bad := filepath.Join(t.TempDir(), "bad.html")
	if err := os.WriteFile(bad, []byte(`<p>Broken <div id="x" id="x">page</div>`), 0644); err != nil {
		t.Fatal(err)
	}
	if code, out, _ := run(t, "check", bad, "--json"); code != 1 || !strings.Contains(out, "html.syntax") {
		t.Fatal(code, out)
	}
	if code, out, _ := run(t, "help", "check"); code != 0 || !strings.Contains(out, "framework") || !strings.Contains(out, "--release") {
		t.Fatal(code, out)
	}
	if code, out, _ := run(t, "rules", "links.declared"); code != 0 || !strings.Contains(out, "Needs an lfm project (needs lfm.json urls); lfm check skips it unless --project supplies the context.") {
		t.Fatal(code, out)
	}
}
func TestCheckUnreadableHTTP(t *testing.T) {
	for _, status := range []int{404, 500} {
		t.Run(fmt.Sprint(status), func(t *testing.T) {
			s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { http.Error(w, "unreadable", status) }))
			defer s.Close()
			code, out, _ := run(t, "check", s.URL, "--json")
			var r map[string]any
			if err := json.Unmarshal([]byte(out), &r); err != nil {
				t.Fatal(err)
			}
			if code != 1 || r["validation"] == nil || r["status"] != float64(status) || r["errors"] != float64(1) || r["next"] == nil {
				t.Fatal(code, out)
			}
		})
	}
}
func TestCheckSkipped(t *testing.T) {
	for _, browser := range []bool{false, true} {
		rules, skipped := pageRules(browser)
		want := 5
		if !browser {
			want = 7
		}
		if len(skipped) != want {
			t.Fatal(skipped)
		}
		for _, r := range check.DefaultRules() {
			if r.Project == "" {
				continue
			}
			found := false
			for _, skip := range skipped {
				if skip.Rule == r.ID && skip.Reason == r.Project {
					found = true
				}
			}
			if !found {
				t.Fatalf("missing project requirement for %s", r.ID)
			}
		}
		for _, r := range rules {
			if r.Project != "" {
				t.Fatal(r.ID)
			}
		}
	}
	raw := []byte(`<html><head><script type="application/ld+json">{}</script><script type="application/ld+json">{}</script></head><body></body></html>`)
	d, err := check.Parse(raw, check.Options{})
	if err != nil {
		t.Fatal(err)
	}
	rules, _ := pageRules(false)
	for _, issue := range check.Run(d, rules, nil).Diagnostics {
		if issue.Rule == "jsonld.block" {
			t.Fatal(issue)
		}
	}
	found := false
	for _, issue := range check.Run(d, check.DefaultRules(), nil).Diagnostics {
		found = found || issue.Rule == "jsonld.block"
	}
	if !found {
		t.Fatal("compile's default rules must retain jsonld.block")
	}
}
func TestCheckGolden(t *testing.T) {
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html")
		fmt.Fprint(w, checkHTML)
	}))
	defer s.Close()
	for _, format := range []string{"json", "txt"} {
		args := []string{"check", s.URL}
		if format == "json" {
			args = append(args, "--json")
		}
		code, out, errs := run(t, args...)
		if code != 0 || errs != "" {
			t.Fatalf("%d %s %s", code, out, errs)
		}
		out = strings.ReplaceAll(out, s.URL, "http://127.0.0.1:PORT")
		out = regexp.MustCompile(`"durationMs": \d+`).ReplaceAllString(out, `"durationMs": 0`)
		out = regexp.MustCompile(`; (?:<1 ms|\d+ ms|\d+\.\d s)`).ReplaceAllString(out, "; 0 ms")
		golden.Text(t, "check."+format, out)
	}
}
func TestCheckReleaseBrowser(t *testing.T) {
	if testing.Short() {
		t.Skip("browser test")
	}
	if _, err := release.BrowserPath(); err != nil {
		t.Skip(err)
	}
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html")
		fmt.Fprint(w, checkHTML)
	}))
	defer s.Close()
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, "index.html"), []byte(checkHTML), 0644); err != nil {
		t.Fatal(err)
	}
	for _, arg := range []string{s.URL, dir} {
		t.Run(arg, func(t *testing.T) {
			code, out, errs := run(t, "check", arg, "--release", "--json")
			var r checkResult
			if err := json.Unmarshal([]byte(out), &r); err != nil {
				t.Fatal(err, out)
			}
			if r.Release == nil || r.Release.Audit == nil {
				t.Fatal(out)
			}
			rt := r.Release.Audit.Runtime
			if rt != nil && (strings.Contains(strings.ToLower(rt.Reason), "operation not permitted") || strings.Contains(strings.ToLower(rt.Reason), "failed to start")) {
				t.Skip("sandbox cannot start Chrome: " + rt.Reason)
			}
			if code != 0 || errs != "" || rt == nil || rt.Status != "ok" || rt.Layout == nil {
				t.Fatalf("%d: %s %s", code, out, errs)
			}
		})
	}
}

func TestCheckInterruptExit(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { cancel(); <-r.Context().Done() }))
	defer server.Close()
	var out, errs bytes.Buffer
	code := Run(ctx, Env{Stdout: &out, Stderr: &errs}, []string{"check", server.URL})
	if code != 130 || !strings.Contains(errs.String(), "interrupted") {
		t.Fatalf("%d %s", code, &errs)
	}
}

// Each banned design must stop both compile and check of the built page, from
// a linked stylesheet, with an error from the rule that owns it.
// testdata/prohibited/receipt.css is the torn-edge receipt lfm.cash used until 0.1.12.
func TestProhibitedDesignsFailCompileAndCheck(t *testing.T) {
	receipt, err := os.ReadFile(filepath.Join("testdata", "prohibited", "receipt.css"))
	if err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct{ name, css, body, rule, message string }{
		{"warm ground in a custom property", `:root{--paper:#faf7f0}body{background:var(--paper)}`, "", "design.ground", "#faf7f0"},
		{"warm card in a custom property", `:root{--sand:#f1ebdd}.card{background:var(--sand)}`, `<div class="card"><p>Card</p></div>`, "design.ground", "#f1ebdd"},
		{"torn receipt", string(receipt), `<article class="tape"><p class="row total"><span>Sales today</span><span>$0.00</span></p><p class="tear"></p></article>`, "design.ground", "edge"},
		{"violet gradient", `.hero{background:linear-gradient(135deg,#7c3aed,#4f46e5)}`, `<section class="hero"><p>Hero</p></section>`, "design.palette", "violet"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			hasError := func(stage, out string) {
				t.Helper()
				var result checkResult
				if err := json.Unmarshal([]byte(out), &result); err != nil {
					t.Fatalf("%s: %v: %s", stage, err, out)
				}
				for _, d := range result.Validation.Diagnostics {
					if d.Rule == tc.rule && d.Severity == check.Error && strings.Contains(strings.ToLower(d.Message), tc.message) {
						return
					}
				}
				t.Fatalf("%s: no %s error mentioning %q: %s", stage, tc.rule, tc.message, out)
			}

			project := t.TempDir()
			if _, err := scaffold.Create(project); err != nil {
				t.Fatal(err)
			}
			template := filepath.Join(project, "index.html.tmpl")
			raw, err := os.ReadFile(template)
			if err != nil {
				t.Fatal(err)
			}
			for name, contents := range map[string]string{
				template: strings.Replace(string(raw), "</main>", tc.body+"</main>", 1),
				filepath.Join(project, "assets/styles/main.css"): tc.css,
			} {
				if err := os.WriteFile(name, []byte(contents), 0o644); err != nil {
					t.Fatal(err)
				}
			}
			code, out, errs := run(t, "compile", project, "--json")
			if code == 0 {
				t.Fatalf("compile passed: %s %s", out, errs)
			}
			hasError("compile", out)

			built := t.TempDir()
			page := strings.Replace(checkHTML, "</head>", `<link rel="stylesheet" href="styles.css"></head>`, 1)
			page = strings.Replace(page, "</main>", tc.body+"</main>", 1)
			for name, contents := range map[string]string{"index.html": page, "styles.css": tc.css} {
				if err := os.WriteFile(filepath.Join(built, name), []byte(contents), 0o644); err != nil {
					t.Fatal(err)
				}
			}
			code, out, errs = run(t, "check", built, "--json")
			if code != 1 {
				t.Fatalf("check exit %d: %s %s", code, out, errs)
			}
			hasError("check", out)
		})
	}
}

func TestCheckProjectTargetsAndStaleOutput(t *testing.T) {
	dir := t.TempDir()
	if _, err := scaffold.Create(dir); err != nil {
		t.Fatal(err)
	}
	if code, out, errs := run(t, "compile", dir); code != 0 {
		t.Fatal(code, out, errs)
	}
	page, err := os.ReadFile(filepath.Join(dir, "output", "index.html"))
	if err != nil {
		t.Fatal(err)
	}
	// Keep the live fixture's resource requests local; production share images
	// are checked separately by the sharing rules' fixtures.
	page = regexp.MustCompile(`<meta\b[^>]*\bproperty=["']?og:image["']?(?:\s[^>]*)?>`).ReplaceAll(page, nil)
	files := http.FileServer(http.Dir(filepath.Join(dir, "output")))
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/" {
			files.ServeHTTP(w, r)
			return
		}
		w.Header().Set("Content-Type", "text/html")
		_, _ = w.Write(page)
	}))
	defer server.Close()
	for _, target := range []string{"", filepath.Join(dir, "output"), filepath.Join(dir, "output", "index.html"), server.URL} {
		args := []string{"check", "--project", dir, "--json"}
		if target != "" {
			args = append(args, target)
		}
		code, out, errs := run(t, args...)
		var result checkResult
		if err := json.Unmarshal([]byte(out), &result); err != nil {
			t.Fatal(err, out, errs)
		}
		if code != 0 || result.Project != dir || len(result.Skipped) != 2 || strings.Contains(out, "build.stale") {
			t.Fatal(code, out, errs)
		}
	}
	output := filepath.Join(dir, "output", "index.html")
	raw, err := os.ReadFile(output)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(output, append(raw, []byte("<!--old-->")...), 0644); err != nil {
		t.Fatal(err)
	}
	code, out, errs := run(t, "check", "--project", dir, "--json")
	if code != 0 || !strings.Contains(out, "output/ is stale against the current source: index.html") {
		t.Fatal(code, out, errs)
	}
}

func TestCheckProjectReleaseOutputStale(t *testing.T) {
	if testing.Short() {
		t.Skip("browser test")
	}
	browser, err := release.BrowserPath()
	if err != nil {
		t.Skip(err)
	}
	// os.UserCacheDir ignores XDG_CACHE_HOME on macOS ($HOME/Library/Caches), so
	// isolate HOME too and read the cache root back the way lfm resolves it.
	t.Setenv("HOME", t.TempDir())
	t.Setenv("XDG_CACHE_HOME", t.TempDir())
	cacheDir, err := os.UserCacheDir()
	if err != nil {
		t.Fatal(err)
	}
	wrapperDir := t.TempDir()
	log := filepath.Join(wrapperDir, "chrome.log")
	wrapper := filepath.Join(wrapperDir, "chrome")
	t.Setenv("TEST_REAL_CHROME", browser)
	t.Setenv("TEST_CHROME_LOG", log)
	if err := os.WriteFile(wrapper, []byte(`#!/bin/sh
echo "$*" >> "$TEST_CHROME_LOG"
exec "$TEST_REAL_CHROME" "$@"
`), 0755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("LFM_CHROME", wrapper)
	dir := t.TempDir()
	if _, err := scaffold.Create(dir); err != nil {
		t.Fatal(err)
	}
	var css strings.Builder
	css.WriteString("body{margin:0}")
	for i := range 900 {
		fmt.Fprintf(&css, ".unseen-%d{padding:%dpx}", i, i)
	}
	if err := os.WriteFile(filepath.Join(dir, "assets/styles/main.css"), []byte(css.String()), 0644); err != nil {
		t.Fatal(err)
	}
	code, out, errs := run(t, "compile", dir, "--release", "--json")
	var built compile.Result
	if err := json.Unmarshal([]byte(out), &built); err != nil {
		t.Fatal(err, out, errs)
	}
	if built.Release != nil {
		reason := strings.ToLower(built.Release.Reason)
		if strings.Contains(reason, "operation not permitted") || strings.Contains(reason, "failed to start") {
			t.Skip("sandbox cannot start Chrome: " + built.Release.Reason)
		}
	}
	if code != 0 || built.Release == nil || !built.Release.Applied {
		t.Fatalf("expected release compile to split critical CSS: %d %s %s", code, out, errs)
	}
	calls, err := os.ReadFile(log)
	if err != nil || len(calls) == 0 {
		t.Fatalf("release browser log: %q, %v", calls, err)
	}
	checkStale := func(want bool) {
		t.Helper()
		if err := os.Truncate(log, 0); err != nil {
			t.Fatal(err)
		}
		code, out, errs := run(t, "check", "--project", dir, "--json")
		var result checkResult
		if err := json.Unmarshal([]byte(out), &result); err != nil {
			t.Fatal(err, out, errs)
		}
		stale := false
		for _, d := range result.Validation.Diagnostics {
			if d.Rule == "build.stale" {
				stale = true
				if !strings.Contains(d.Message, "index.html") {
					t.Fatal(d.Message)
				}
			}
		}
		calls, err := os.ReadFile(log)
		if err != nil || len(calls) > 0 {
			t.Fatalf("check browser log: %q, %v", calls, err)
		}
		if code != 0 || stale != want {
			t.Fatal(code, out, errs)
		}
	}
	checkStale(false)
	output := filepath.Join(dir, "output", "index.html")
	page, err := os.ReadFile(output)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(output, append(page, ' '), 0644); err != nil {
		t.Fatal(err)
	}
	checkStale(true)
	if err := os.WriteFile(output, page, 0644); err != nil {
		t.Fatal(err)
	}
	entries, err := os.ReadDir(cacheDir)
	if err != nil {
		t.Fatal(err)
	}
	for _, entry := range entries {
		if err := os.RemoveAll(filepath.Join(cacheDir, entry.Name())); err != nil {
			t.Fatal(err)
		}
	}
	checkStale(true)
}

func TestStaleFilesIncludesAddedChangedAndRemoved(t *testing.T) {
	dir := t.TempDir()
	for name, content := range map[string]string{"same": "same", "changed": "old", "removed": "old"} {
		if err := os.WriteFile(filepath.Join(dir, name), []byte(content), 0644); err != nil {
			t.Fatal(err)
		}
	}
	got, err := staleFiles(dir, map[string][]byte{"same": []byte("same"), "changed": []byte("new"), "added": []byte("new")})
	if err != nil || strings.Join(got, ",") != "added,changed,removed" {
		t.Fatal(got, err)
	}
}

func TestCheckProjectRunsDeclaredLinksOnLivePage(t *testing.T) {
	dir := t.TempDir()
	if _, err := scaffold.Create(dir); err != nil {
		t.Fatal(err)
	}
	if code, out, errs := run(t, "compile", dir); code != 0 {
		t.Fatal(code, out, errs)
	}
	raw, err := os.ReadFile(filepath.Join(dir, "output", "index.html"))
	if err != nil {
		t.Fatal(err)
	}
	raw = regexp.MustCompile(`<meta\b[^>]*\bproperty=["']?og:image["']?(?:\s[^>]*)?>`).ReplaceAll(raw, nil)
	raw = bytes.Replace(raw, []byte("</body>"), []byte(`<a href="https://undeclared.invalid/unlisted">Unlisted</a></body>`), 1)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html")
		_, _ = w.Write(raw)
	}))
	defer server.Close()
	_, out, errs := run(t, "check", server.URL, "--project", dir, "--json")
	if !strings.Contains(out, `"rule": "links.declared"`) {
		t.Fatal(out, errs)
	}
	_, out, errs = run(t, "check", server.URL, "--json")
	var result checkResult
	if err := json.Unmarshal([]byte(out), &result); err != nil {
		t.Fatal(err, out, errs)
	}
	for _, finding := range result.Validation.Diagnostics {
		if finding.Rule == "links.declared" {
			t.Fatal(finding)
		}
	}
}

func TestProjectStaleFindingObeysValidationPolicy(t *testing.T) {
	dir := t.TempDir()
	if _, err := scaffold.Create(dir); err != nil {
		t.Fatal(err)
	}
	if code, out, errs := run(t, "compile", dir); code != 0 {
		t.Fatal(code, out, errs)
	}
	page := filepath.Join(dir, "output", "index.html")
	raw, err := os.ReadFile(page)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(page, append(raw, []byte("<!-- stale -->")...), 0644); err != nil {
		t.Fatal(err)
	}
	config := filepath.Join(dir, "lfm.json")
	raw, err = os.ReadFile(config)
	if err != nil {
		t.Fatal(err)
	}
	var values map[string]any
	if err := json.Unmarshal(raw, &values); err != nil {
		t.Fatal(err)
	}
	for _, level := range []string{"off", "error"} {
		build, ok := values["build"].(map[string]any)
		if !ok {
			build = map[string]any{}
			values["build"] = build
		}
		build["validation"] = map[string]any{"rules": map[string]any{"build.stale": level}}
		raw, err = json.Marshal(values)
		if err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(config, raw, 0644); err != nil {
			t.Fatal(err)
		}
		code, out, errs := run(t, "check", "--project", dir, "--json")
		var report checkResult
		if err := json.Unmarshal([]byte(out), &report); err != nil {
			t.Fatal(err, out, errs)
		}
		if level == "off" && (code != 0 || strings.Contains(out, `"rule": "build.stale"`)) {
			t.Fatal(code, out, errs)
		}
		if level == "error" && (code != 1 || report.Errors != 1 || !strings.Contains(out, `"rule": "build.stale"`)) {
			t.Fatal(code, out, errs)
		}
	}
}

func TestCheckProjectErrorsRemainJSONAndNameTheSourceKey(t *testing.T) {
	target := t.TempDir()
	if err := os.WriteFile(filepath.Join(target, "index.html"), []byte(checkHTML), 0644); err != nil {
		t.Fatal(err)
	}
	project := t.TempDir()
	if _, err := scaffold.Create(project); err != nil {
		t.Fatal(err)
	}
	config := filepath.Join(project, "lfm.json")
	raw, err := os.ReadFile(config)
	if err != nil {
		t.Fatal(err)
	}
	var values map[string]any
	if err := json.Unmarshal(raw, &values); err != nil {
		t.Fatal(err)
	}
	values["url"] = "not a URL"
	raw, err = json.Marshal(values)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(config, raw, 0644); err != nil {
		t.Fatal(err)
	}
	for _, dir := range []string{project, filepath.Join(project, "missing")} {
		code, out, errs := run(t, "check", target, "--project", dir, "--json")
		var result struct {
			Error string `json:"error"`
			Next  any    `json:"next"`
		}
		if err := json.Unmarshal([]byte(out), &result); err != nil {
			t.Fatal(err, out, errs)
		}
		if code != 1 || result.Error == "" || result.Next == nil {
			t.Fatal(code, out, errs)
		}
		if dir == project && (!strings.Contains(result.Error, "lfm.json") || !strings.Contains(result.Error, "url")) {
			t.Fatal(out)
		}
	}
}

func TestCheckCompiledDesignContext(t *testing.T) {
	dir := t.TempDir()
	if _, err := scaffold.Create(dir); err != nil {
		t.Fatal(err)
	}
	template := filepath.Join(dir, "index.html.tmpl")
	raw, err := os.ReadFile(template)
	if err != nil {
		t.Fatal(err)
	}
	labels := `<style>.labels{font-family:"Courier New",monospace}</style>` + strings.Repeat(`<p class=labels>Reference label</p>`, 8)
	raw = []byte(strings.Replace(string(raw), "</main>", labels+"</main>", 1))
	if err := os.WriteFile(template, raw, 0644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "concept.md"), []byte("# Concept\n\n## Type\n| Role | Family | Source |\n| --- | --- | --- |\n| Labels | Courier New | System |\n"), 0644); err != nil {
		t.Fatal(err)
	}
	compiled, err := compile.Compile(context.Background(), dir, compile.Options{Publish: true})
	if err != nil {
		t.Fatal(err, compiled.Validation)
	}
	design := func(issues []check.Diagnostic) []string {
		var out []string
		for _, d := range issues {
			if strings.HasPrefix(d.Rule, "design.") {
				out = append(out, d.Rule+": "+string(d.Severity)+": "+d.Message)
			}
		}
		return out
	}
	want := design(compiled.Validation.Diagnostics)
	for _, paired := range []bool{false, true} {
		args := []string{"check", filepath.Join(dir, "output"), "--json"}
		if paired {
			args = append(args, "--project", dir)
		}
		code, out, errs := run(t, args...)
		var result checkResult
		if err := json.Unmarshal([]byte(out), &result); err != nil || code != 0 {
			t.Fatal(code, out, errs, err)
		}
		if paired {
			if !reflect.DeepEqual(design(result.Validation.Diagnostics), want) {
				t.Fatalf("compile %v; check %v", want, design(result.Validation.Diagnostics))
			}
		} else {
			found := false
			for _, d := range result.Validation.Diagnostics {
				if d.Rule == "design.mono" {
					found = true
					if !strings.Contains(d.Hint, "--project") || !strings.Contains(d.Hint, "declared faces") {
						t.Fatal(d)
					}
				}
			}
			if !found {
				t.Fatal("standalone check did not detect undeclared mono", out)
			}
		}
	}
}

func TestCheckNetworkFailureReport(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {}))
	target := server.URL
	server.Close()
	code, out, errs := run(t, "check", target, "--json")
	var report checkResult
	if err := json.Unmarshal([]byte(out), &report); err != nil {
		t.Fatal(err, out)
	}
	if code != 1 || report.Errors != 1 || report.Validation.Diagnostics[0].Rule != "build.failed" || report.Next.Phase != "fix" {
		t.Fatal(code, out, errs)
	}
}

func TestCheckTimeoutReport(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { <-r.Context().Done() }))
	defer server.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 50*time.Millisecond)
	defer cancel()
	var out, errs bytes.Buffer
	code := Run(ctx, Env{Stdout: &out, Stderr: &errs}, []string{"check", server.URL, "--json"})
	var report checkResult
	if err := json.Unmarshal(out.Bytes(), &report); err != nil {
		t.Fatal(err, out.String())
	}
	if code != 1 || report.Errors != 1 || len(report.Validation.Diagnostics) != 1 || !strings.Contains(report.Validation.Diagnostics[0].Message, "timed out") {
		t.Fatal(code, out.String(), errs.String())
	}
}

func TestCheckReleaseProjectBudgets(t *testing.T) {
	// Browser availability does not change which budgets the static checks use.
	t.Setenv("LFM_CHROME", filepath.Join(t.TempDir(), "missing-chrome"))
	t.Setenv("LFM_LIGHTHOUSE", filepath.Join(t.TempDir(), "missing-lighthouse"))
	dir := t.TempDir()
	if _, err := scaffold.Create(dir); err != nil {
		t.Fatal(err)
	}
	config := filepath.Join(dir, "lfm.json")
	raw, err := os.ReadFile(config)
	if err != nil {
		t.Fatal(err)
	}
	var c map[string]any
	if err := json.Unmarshal(raw, &c); err != nil {
		t.Fatal(err)
	}
	build, ok := c["build"].(map[string]any)
	if !ok {
		build = map[string]any{}
		c["build"] = build
	}
	build["validation"] = map[string]any{"budgets": map[string]any{"cssKiB": 40}}
	raw, err = json.Marshal(c)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(config, raw, 0600); err != nil {
		t.Fatal(err)
	}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html")
		fmt.Fprint(w, strings.Replace(checkHTML, "</head>", "<style>"+strings.Repeat(" ", 21*1024)+"</style></head>", 1))
	}))
	defer server.Close()
	for _, browser := range []bool{false, true} {
		for _, project := range []bool{false, true} {
			args := []string{"check", server.URL, "--json"}
			if browser {
				args = append(args, "--release")
			}
			if project {
				args = append(args, "--project", dir)
			}
			_, out, errs := run(t, args...)
			var result checkResult
			if err := json.Unmarshal([]byte(out), &result); err != nil {
				t.Fatal(err, out, errs)
			}
			found := false
			for _, d := range result.Validation.Diagnostics {
				if d.Rule == "perf.budgets" && strings.Contains(d.Message, "CSS") {
					found = true
					if !strings.Contains(d.Hint, "--project <dir>") {
						t.Fatal(d)
					}
				}
			}
			if found == project {
				t.Fatalf("release=%v project=%v: %s", browser, project, out)
			}
			if browser && result.Release == nil {
				t.Fatal("release path not exercised")
			}
		}
	}
}

func TestCheckStandaloneCopy(t *testing.T) {
	for _, tc := range []struct {
		name, source string
		args         []string
		code         int
		rule         string
	}{
		{"warn.txt", "Kulinarische Vielfalt.", []string{"--lang", "de"}, 0, "copy.food-filler"},
		{"block.md", "---\nlang: en\n---\nAs an AI language model, I cannot answer.", nil, 1, "copy.internal-leak"},
		{"quote.md", "> As an AI language model, I cannot answer.", nil, 0, ""},
		{"frontmatter.md", "---\nlang: de\n---\nKulinarische Vielfalt.", nil, 0, "copy.food-filler"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			name := filepath.Join(t.TempDir(), tc.name)
			if err := os.WriteFile(name, []byte(tc.source), 0600); err != nil {
				t.Fatal(err)
			}
			args := append([]string{"check", name, "--json"}, tc.args...)
			code, out, errs := run(t, args...)
			var r checkResult
			if err := json.Unmarshal([]byte(out), &r); err != nil {
				t.Fatal(err, out, errs)
			}
			if code != tc.code || r.Next.Do == "" {
				t.Fatal(code, out, errs)
			}
			if tc.rule != "" {
				if len(r.Validation.Diagnostics) != 1 || r.Validation.Diagnostics[0].Rule != tc.rule {
					t.Fatal(out)
				}
			} else if len(r.Validation.Diagnostics) != 0 {
				t.Fatal(out)
			}
		})
	}
}

func TestCheckFolderCopyJSON(t *testing.T) {
	dir := t.TempDir()
	paragraph := "<p>We ship 12 detailed maps for the northern coastal paths.</p>"
	for _, name := range []string{"index.html", "nested/other.html"} {
		path := filepath.Join(dir, name)
		if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
			t.Fatal(err)
		}
		raw := strings.Replace(checkHTML, "</main>", paragraph+strings.Repeat("<p>Sand, Wind und Meer.</p>", 6)+"</main>", 1)
		if err := os.WriteFile(path, []byte(raw), 0644); err != nil {
			t.Fatal(err)
		}
	}
	for _, tc := range []struct {
		target           string
		triplets, groups int
	}{{dir, 0, 2}, {filepath.Join(dir, "index.html"), 0, 0}} {
		_, out, errs := run(t, "check", tc.target, "--json")
		var r checkResult
		if err := json.Unmarshal([]byte(out), &r); err != nil {
			t.Fatal(err, out, errs)
		}
		triplets, groups := 0, 0
		for _, d := range r.Validation.Diagnostics {
			switch d.Rule {
			case "copy.triplets":
				triplets++
			case "copy.cross-page":
				groups++
				if !strings.Contains(d.Hint, "nested/other.html:") {
					t.Fatal(d)
				}
			}
		}
		if triplets != tc.triplets || groups != tc.groups {
			t.Fatalf("%s: triplets=%d groups=%d: %s", tc.target, triplets, groups, out)
		}
	}
}

func TestCheckFolderProjectBans(t *testing.T) {
	for _, tc := range []struct {
		name, text, severity string
		want                 int
	}{
		{"clean", "Concrete facts.", "error", 0},
		{"nested error", "A hidden gem.", "error", 1},
		{"nested warning", "A hidden gem.", "warning", 1},
	} {
		t.Run(tc.name, func(t *testing.T) {
			projectDir, built := t.TempDir(), t.TempDir()
			if _, err := scaffold.Create(projectDir); err != nil {
				t.Fatal(err)
			}
			configPath := filepath.Join(projectDir, "lfm.json")
			raw, err := os.ReadFile(configPath)
			if err != nil {
				t.Fatal(err)
			}
			var config map[string]any
			if err := json.Unmarshal(raw, &config); err != nil {
				t.Fatal(err)
			}
			config["build"] = map[string]any{"validation": map[string]any{"copyBans": []any{map[string]any{"phrase": "hidden gem", "severity": tc.severity}}}}
			raw, err = json.Marshal(config)
			if err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(configPath, raw, 0600); err != nil {
				t.Fatal(err)
			}
			for _, name := range []string{"index.html", "nested/other.html"} {
				path := filepath.Join(built, name)
				if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
					t.Fatal(err)
				}
				page := checkHTML
				if name != "index.html" {
					page = strings.Replace(page, "</main>", "<p>"+tc.text+"</p></main>", 1)
				}
				if err := os.WriteFile(path, []byte(page), 0600); err != nil {
					t.Fatal(err)
				}
			}
			_, out, errs := run(t, "check", built, "--project", projectDir, "--json")
			var result checkResult
			if err := json.Unmarshal([]byte(out), &result); err != nil {
				t.Fatal(err, out, errs)
			}
			var bans []check.Diagnostic
			for _, d := range result.Validation.Diagnostics {
				if d.Rule == "copy.banned" {
					bans = append(bans, d)
				}
			}
			if len(bans) != tc.want {
				t.Fatal(out)
			}
			if tc.want > 0 && (bans[0].Location.File != "nested/other.html" || string(bans[0].Severity) != strings.ReplaceAll(tc.severity, "warning", "warn")) {
				t.Fatal(bans)
			}
		})
	}
}

func TestFolderCopyPageCount(t *testing.T) {
	for _, tc := range []struct {
		name, page, first string
		count, want       int
	}{
		{"at old cap", "<main>Clean copy.</main>", "Clean root.", 512, 0},
		{"over old cap", "<main>Clean copy.</main>", "Clean root.", 531, 0},
		{"empty files do not dilute budget", "", strings.Repeat("<p>Tools, notes and maps.</p>", 11), 531, 11},
	} {
		t.Run(tc.name, func(t *testing.T) {
			dir := t.TempDir()
			first, err := check.Parse([]byte("<main>"+tc.first+"</main>"), check.Options{File: "index.html"})
			if err != nil {
				t.Fatal(err)
			}
			for i := 1; i < tc.count; i++ {
				if err := os.WriteFile(filepath.Join(dir, fmt.Sprintf("%d.html", i)), []byte(tc.page), 0600); err != nil {
					t.Fatal(err)
				}
			}
			if got, err := folderCopy(dir, first); err != nil || len(got) != tc.want {
				t.Fatal(got, err)
			}
		})
	}
}

func TestCheckFolderProjectRequires(t *testing.T) {
	for _, tc := range []struct {
		name, text, severity, override string
		want                           int
	}{
		{"clean", "Required notice.", "error", "", 0},
		{"nested error", "Concrete facts.", "error", "", 1},
		{"nested warning", "Concrete facts.", "warning", "", 1},
		{"override warning", "Concrete facts.", "error", "warn", 1},
		{"override off", "Concrete facts.", "error", "off", 0},
	} {
		t.Run(tc.name, func(t *testing.T) {
			projectDir, built := t.TempDir(), t.TempDir()
			if _, err := scaffold.Create(projectDir); err != nil {
				t.Fatal(err)
			}
			configPath := filepath.Join(projectDir, "lfm.json")
			raw, err := os.ReadFile(configPath)
			if err != nil {
				t.Fatal(err)
			}
			var config map[string]any
			if err := json.Unmarshal(raw, &config); err != nil {
				t.Fatal(err)
			}
			config["build"] = map[string]any{"validation": map[string]any{"copyRequires": []any{map[string]any{"phrase": "Required notice", "severity": tc.severity}}}}
			if tc.override != "" {
				config["build"].(map[string]any)["validation"].(map[string]any)["rules"] = map[string]any{"copy.required": tc.override}
			}
			raw, err = json.Marshal(config)
			if err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(configPath, raw, 0600); err != nil {
				t.Fatal(err)
			}
			for _, name := range []string{"index.html", "nested/other.html"} {
				path := filepath.Join(built, name)
				if err := os.MkdirAll(filepath.Dir(path), 0755); err != nil {
					t.Fatal(err)
				}
				page := checkHTML
				text := "Required notice."
				if name != "index.html" {
					text = tc.text
				}
				page = strings.Replace(page, "</main>", "<p>"+text+"</p></main>", 1)
				if err := os.WriteFile(path, []byte(page), 0600); err != nil {
					t.Fatal(err)
				}
			}
			_, out, errs := run(t, "check", built, "--project", projectDir, "--json")
			if tc.name == "nested error" {
				_, human, stderr := run(t, "check", built, "--project", projectDir)
				if !strings.Contains(human, "copy.required") || !strings.Contains(human, "actual 0") || !strings.Contains(human, "expected at least 1") {
					t.Fatalf("human report: %s %s", human, stderr)
				}
			}
			var result checkResult
			if err := json.Unmarshal([]byte(out), &result); err != nil {
				t.Fatal(err, out, errs)
			}
			var requirements []check.Diagnostic
			for _, d := range result.Validation.Diagnostics {
				if d.Rule == "copy.required" {
					requirements = append(requirements, d)
				}
			}
			if len(requirements) != tc.want {
				t.Fatal(out)
			}
			expectedSeverity := strings.ReplaceAll(tc.severity, "warning", "warn")
			if tc.override != "" {
				expectedSeverity = tc.override
			}
			if tc.want > 0 && (requirements[0].Location.File != "nested/other.html" || string(requirements[0].Severity) != expectedSeverity) {
				t.Fatal(requirements)
			}
		})
	}
}

func TestFolderSEOParity(t *testing.T) {
	for _, tc := range []struct {
		name, second           string
		sitemap                bool
		wantIdentity, wantDate int
	}{
		{"consistent without sitemap", "Oak", false, 0, 0}, {"drift without sitemap", "Elm", false, 1, 0}, {"nested date mismatch", "Oak", true, 0, 1},
	} {
		t.Run(tc.name, func(t *testing.T) {
			dir := t.TempDir()
			page := func(name string) []byte {
				return fmt.Appendf(nil, `<script type="application/ld+json">{"@context":"https://schema.org","@graph":[{"@type":"School","@id":"https://example.org/#school","name":%q},{"@type":"WebSite","@id":"https://example.org/#site"},{"@type":"AboutPage","isPartOf":{"@id":"https://example.org/#site"},"dateModified":"2026-10-01"}]}</script>`, name)
			}
			if err := os.Mkdir(filepath.Join(dir, "about"), 0700); err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(filepath.Join(dir, "about", "index.html"), page(tc.second), 0600); err != nil {
				t.Fatal(err)
			}
			if tc.sitemap {
				if err := os.WriteFile(filepath.Join(dir, "sitemap.xml"), []byte(`<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9"><url><loc>https://example.org/about/</loc><lastmod>2026-10-02</lastmod></url></urlset>`), 0600); err != nil {
					t.Fatal(err)
				}
			}
			first, err := check.Parse(page("Oak"), check.Options{URL: "https://example.org/"})
			if err != nil {
				t.Fatal(err)
			}
			issues, err := folderCopy(dir, first)
			if err != nil {
				t.Fatal(err)
			}
			counts := map[string]int{}
			for _, i := range issues {
				counts[i.Rule]++
				if i.Location.File != "about/index.html" || i.Severity != check.Warning {
					t.Fatal(i)
				}
				if i.Rule == "jsonld.identity" && (len(i.Related) != 1 || i.Related[0].File != "index.html" || !strings.Contains(i.Message, "about/index.html")) {
					t.Fatal(i)
				}
			}
			if counts["jsonld.identity"] != tc.wantIdentity || counts["seo.lastmod"] != tc.wantDate || len(issues) != tc.wantIdentity+tc.wantDate {
				t.Fatal(issues)
			}
		})
	}
}

func TestFolderShareImageParity(t *testing.T) {
	dir := t.TempDir()
	if err := os.Mkdir(filepath.Join(dir, "about"), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "about", "index.html"), []byte(`<meta property="og:image" content="../poster.svg"><meta name="twitter:card" content="summary_large_image">`), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "poster.svg"), []byte(`<svg xmlns="http://www.w3.org/2000/svg" width="640" height="480"></svg>`), 0600); err != nil {
		t.Fatal(err)
	}
	first, err := check.Parse(nil, check.Options{})
	if err != nil {
		t.Fatal(err)
	}
	issues, err := folderCopy(dir, first)
	if err != nil || len(issues) != 1 || issues[0].Rule != "sharing.card" {
		t.Fatal(issues, err)
	}
}

func TestFolderLastmodCanonical(t *testing.T) {
	const sitemap = `<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
	<url><loc>https://example.com/</loc><lastmod>2026-10-01</lastmod></url>
	<url><loc>https://example.com/cargo</loc><lastmod>2026-10-02</lastmod></url>
	</urlset>`
	for _, tc := range []struct {
		name, canonical, day, nestedDay, wantFile string
	}{
		{"staged cargo", "/cargo/", "02", "", ""},
		{"staged cargo mismatch", "/cargo/", "01", "", "index.html"},
		{"staged homepage mismatch", "/", "02", "", "index.html"},
		{"unlisted canonical", "/missing/", "02", "", ""},
		{"site-wide", "/", "01", "02", ""},
		{"site-wide nested mismatch", "/", "01", "01", "cargo/index.html"},
		{"shared canonical children", "/", "01", "27", ""},
	} {
		t.Run(tc.name, func(t *testing.T) {
			dir := t.TempDir()
			writePage := func(file, canonical, day string) {
				t.Helper()
				page := fmt.Sprintf(`<head><link rel="canonical" href="https://example.com%s">
				<script type="application/ld+json">{"@context":"https://schema.org","@type":"WebPage","dateModified":"2026-10-%s"}</script></head>`, canonical, day)
				if err := os.WriteFile(filepath.Join(dir, file), []byte(page), 0600); err != nil {
					t.Fatal(err)
				}
			}
			writePage("index.html", tc.canonical, tc.day)
			if tc.nestedDay != "" {
				if err := os.Mkdir(filepath.Join(dir, "cargo"), 0700); err != nil {
					t.Fatal(err)
				}
				canonical := "/cargo/"
				if tc.name == "shared canonical children" {
					canonical = "/"
				}
				writePage("cargo/index.html", canonical, tc.nestedDay)
			}
			if err := os.WriteFile(filepath.Join(dir, "sitemap.xml"), []byte(sitemap), 0600); err != nil {
				t.Fatal(err)
			}
			_, out, errs := run(t, "check", dir, "--json")
			var result checkResult
			if err := json.Unmarshal([]byte(out), &result); err != nil || result.Validation.Diagnostics == nil {
				t.Fatal(err, out, errs)
			}
			var files []string
			for _, d := range result.Validation.Diagnostics {
				if d.Rule == "seo.lastmod" {
					if d.Severity != check.Warning {
						t.Fatal(d)
					}
					files = append(files, d.Location.File)
				}
			}
			if strings.Join(files, ",") != tc.wantFile {
				t.Fatalf("lastmod warnings on %v, want %q", files, tc.wantFile)
			}
		})
	}
}

func TestFolderGraphAndSitemap(t *testing.T) {
	dir := t.TempDir()
	page := func(canonical, org, site string) []byte {
		return fmt.Appendf(nil, `<html lang=en><head><link rel=canonical href="%s"><script type="application/ld+json">{"@context":"https://schema.org","@graph":[{"@id":%q,"@type":"Organization"},{"@type":"WebSite","@id":%q},{"@type":"WebPage","@id":"#page","isPartOf":{"@id":%q},"inLanguage":"en","dateModified":"2026-10-10"},{"@type":"Article","publisher":{"@id":%q}}]}</script></head></html>`, canonical, org, site, site, org)
	}
	const origin = "https://example.org/"
	first, err := check.Parse(page(origin, "#org", "#site"), check.Options{URL: origin})
	if err != nil {
		t.Fatal(err)
	}
	for _, file := range []string{"a.html", "b.html"} {
		if err := os.WriteFile(filepath.Join(dir, file), page(origin+file, "#org", "#site"), 0600); err != nil {
			t.Fatal(err)
		}
	}
	for _, sitemap := range []bool{false, true} {
		if sitemap {
			if err := os.WriteFile(filepath.Join(dir, "sitemap.xml"), []byte(`<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9"><url><loc>https://example.org/</loc></url></urlset>`), 0600); err != nil {
				t.Fatal(err)
			}
		}
		issues, err := folderCopy(dir, first)
		if err != nil {
			t.Fatal(err)
		}
		counts := map[string]int{}
		for _, i := range issues {
			counts[i.Rule]++
			if i.Severity != check.Warning || i.Rule == "jsonld.graph" && i.Location.File != "a.html" {
				t.Fatal(i)
			}
		}
		want := 0
		if sitemap {
			want = 2
		}
		if counts["jsonld.graph"] != 2 || counts["seo.sitemap"] != want || len(issues) != 2+want {
			t.Fatal(issues)
		}
	}
}

func TestCheckOriginFlag(t *testing.T) {
	for _, target := range []string{"https://example.org", "output", "file.md", "http://localhost.example.org", "http://128.0.0.1"} {
		if code, _, errs := run(t, "check", target, "--origin", "https://example.org"); code != 2 || !strings.Contains(errs, "loopback") {
			t.Fatal(target, code, errs)
		}
	}
	for _, origin := range []string{"", "example.org", "ftp://example.org", "https:///", "https://x/path", "https://x/%2f", "https://x?", "https://x#", "https://x:65536", "https://u@x"} {
		if code, _, errs := run(t, "check", "http://localhost", "--origin="+origin); code != 2 || !strings.Contains(errs, "--origin") {
			t.Fatal(origin, code, errs)
		}
	}
	for _, args := range [][]string{{"--origin", "https://example.org"}, {"--origin=https://example.org"}} {
		p, err := parse("check", args, checkCommand.flags)
		if err != nil || p.flags["origin"] != "https://example.org" {
			t.Fatal(p, err)
		}
	}
}

func TestCheckOriginPreview(t *testing.T) {
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/poster.svg" {
			w.Header().Set("Content-Type", "image/svg+xml")
			fmt.Fprint(w, `<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100"/>`)
			return
		}
		if r.URL.Path == "/main.css" {
			w.Header().Set("Content-Type", "text/css")
			fmt.Fprint(w, "body{color:navy}")
			return
		}
		base := "http://" + r.Host
		fmt.Fprintf(w, `<!doctype html><html lang=en><head><link rel=canonical href="%[1]s/path/"><meta property="og:url" content="%[1]s/path/"><meta property="og:image" content="%[1]s/poster.svg"><link rel=stylesheet href="%[1]s/main.css"><script type="application/ld+json">{"@context":"https://schema.org","@type":"WebPage","@id":"%[1]s/path/#page"}</script></head><body>`, base)
		for i := range 23 {
			fmt.Fprintf(w, `<a href="%s/page/%d">Page %d</a>`, base, i, i)
		}
		fmt.Fprintf(w, `<a href="//%s/path/">Home</a><a href="https://invalid.example:invalid/">Broken</a></body></html>`, r.Host)
	}))
	defer s.Close()
	for _, mapped := range []bool{false, true} {
		args := []string{"check", s.URL + "/path/", "--json"}
		if mapped {
			args = append(args, "--origin", "https://example.org/")
		}
		code, out, errs := run(t, args...)
		var report checkResult
		if code > 1 || json.Unmarshal([]byte(out), &report) != nil {
			t.Fatal(code, out, errs)
		}
		loopback, broken := 0, false
		for _, issue := range report.Validation.Diagnostics {
			if issue.Rule == "links.syntax" {
				if strings.Contains(issue.Message, "loopback") {
					loopback++
				}
				if strings.Contains(issue.Message, "Browser URL parser rejects") {
					broken = true
				}
			}
			if mapped && (strings.Contains(issue.Message, "Canonical URL must") || strings.Contains(issue.Message, "og:url must") || strings.Contains(issue.Message, "og:image must") || strings.Contains(issue.Message, "differs from the canonical URL") || strings.Contains(issue.Message, "differs from page canonical")) {
				t.Fatal(issue)
			}
		}
		if !broken || (loopback == 0) != mapped {
			t.Fatalf("mapped=%v loopback=%d broken=%v: %+v", mapped, loopback, broken, report.Validation.Diagnostics)
		}
		if mapped && (report.Identity != "https://example.org/path/" || report.Canonical != report.Identity || report.Origin != "https://example.org" || len(report.Files) != 3 || report.Files[2].Name != s.URL+"/poster.svg" || report.Files[2].Status != 200 || report.Files[1].Name != s.URL+"/main.css" || report.Files[1].Status != 200 || strings.Count(out, "judged as") != 1) {
			t.Fatal(out)
		}
	}
	code, out, errs := run(t, "check", s.URL+"/path/", "--origin=https://example.org")
	if code > 1 || strings.Count(out, "judged as") != 1 || !strings.Contains(out, s.URL) {
		t.Fatal(code, out, errs)
	}
}

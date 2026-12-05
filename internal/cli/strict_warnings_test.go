package cli

import (
	"encoding/json"
	"fmt"
	"io/fs"
	"maps"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/Anonyfox/lfm/internal/testproject"
)

const wantStrictNext = "fix the warnings above; --strict-warnings treats warnings as failures."

func strictRun(t *testing.T, want int, args ...string) string {
	t.Helper()
	code, out, errs := run(t, args...)
	if code != want {
		t.Fatalf("%v: exit %d, want %d\n%s%s", args, code, want, out, errs)
	}
	return out
}

func strictWarningReport(t *testing.T, args ...string) {
	t.Helper()
	var r struct {
		Errors, Warnings int
		StrictWarnings   *bool
		Next             next
	}
	for _, strict := range []bool{false, true} {
		flags := append([]string{}, args...)
		code := 0
		if strict {
			flags = append(flags, "--strict-warnings")
			code = 1
		}
		out := strictRun(t, code, append(flags, "--json")...)
		if err := json.Unmarshal([]byte(out), &r); err != nil {
			t.Fatal(err, out)
		}
		if r.Errors != 0 || r.Warnings == 0 || strict != (r.StrictWarnings != nil) {
			t.Fatal(out)
		}
		if strict {
			if !*r.StrictWarnings || r.Next.Phase != "review" || r.Next.Do != wantStrictNext {
				t.Fatal(out)
			}
			out = strictRun(t, code, flags...)
			if !strings.Contains(out, fmt.Sprintf("strict: %d warning(s) fail this run (--strict-warnings)\n", r.Warnings)) || !strings.Contains(out, wantStrictNext) {
				t.Fatal(out)
			}
			if args[0] == "compile" && !strings.Contains(out, "compiled → output/") {
				t.Fatal(out)
			}
		}
	}
}

func TestStrictWarningsCheck(t *testing.T) {
	dir := examplePage(t)
	strictRun(t, 0, "compile", dir)
	output := filepath.Join(dir, "output")
	for _, args := range [][]string{{output}, {filepath.Join(output, "index.html")}, {"--project", dir}} {
		strictWarningReport(t, append([]string{"check"}, args...)...)
	}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { fmt.Fprint(w, checkHTML) }))
	defer server.Close()
	strictWarningReport(t, "check", server.URL)
	md := filepath.Join(dir, "copy.md")
	write := func(s string) {
		t.Helper()
		if err := os.WriteFile(md, []byte(s), 0644); err != nil {
			t.Fatal(err)
		}
	}
	write("---\nlang: de\n---\nKulinarische Vielfalt.")
	strictWarningReport(t, "check", md)
	write("Count the oak trees along the path.")
	strictRun(t, 0, "check", md, "--strict-warnings")
	bad := filepath.Join(dir, "bad.html")
	if err := os.WriteFile(bad, []byte("<p>Broken <div id=x id=x>page</div>"), 0644); err != nil {
		t.Fatal(err)
	}
	strictRun(t, 1, "check", bad)
	if out := strictRun(t, 1, "check", bad, "--strict-warnings"); strings.Contains(out, "strict:") {
		t.Fatal(out)
	}
}

func outputBytes(t *testing.T, dir string) map[string]string {
	t.Helper()
	tree := os.DirFS(filepath.Join(dir, "output"))
	result := map[string]string{}
	err := fs.WalkDir(tree, ".", func(path string, d fs.DirEntry, err error) error {
		if err != nil || d.IsDir() {
			return err
		}
		data, err := fs.ReadFile(tree, path)
		result[path] = string(data)
		return err
	})
	if err != nil || result["index.html"] == "" {
		t.Fatal("missing output", err)
	}
	return result
}

func TestStrictWarningsCompile(t *testing.T) {
	dir := examplePage(t)
	strictRun(t, 0, "compile", dir)
	want := outputBytes(t, dir)
	if err := os.RemoveAll(filepath.Join(dir, "output")); err != nil {
		t.Fatal(err)
	}
	strictRun(t, 1, "compile", dir, "--strict-warnings")
	if !maps.Equal(outputBytes(t, dir), want) {
		t.Fatal("strict compile changed output bytes")
	}
	strictWarningReport(t, "compile", dir)
	testproject.Configure(t, dir, func(c map[string]any) {
		c["url"] = "https://tagungsrechner.de/"
		c["data"].(map[string]any)["eyebrow"] = "01 / Tagungsplanung"
	})
	css := filepath.Join(dir, "assets", "styles", "main.css")
	data, err := os.ReadFile(css)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(css, append(data, "\nh1 { font-family: Georgia, serif; }\n"...), 0644); err != nil {
		t.Fatal(err)
	}
	strictRun(t, 0, "compile", dir)
	strictRun(t, 0, "check", "--project", dir, "--strict-warnings")
	clean := outputBytes(t, dir)
	strictRun(t, 0, "compile", dir, "--strict-warnings")
	if !maps.Equal(outputBytes(t, dir), clean) {
		t.Fatal("clean output changed")
	}
	if err := os.WriteFile(filepath.Join(dir, "lfm.json"), []byte("{"), 0644); err != nil {
		t.Fatal(err)
	}
	strictRun(t, 1, "compile", dir)
	if out := strictRun(t, 1, "compile", dir, "--strict-warnings"); strings.Contains(out, "strict:") || !maps.Equal(outputBytes(t, dir), clean) {
		t.Fatal(out)
	}
}

func TestStrictWarningsHelpAndUsage(t *testing.T) {
	for _, cmd := range []string{"compile", "check"} {
		t.Run(cmd, func(t *testing.T) {
			if out := strictRun(t, 0, "help", cmd); !strings.Contains(out, "--strict-warnings") {
				t.Error("missing flag in help")
			}
			for _, flag := range []string{"--strict-warnings=true", "--strict-warning"} {
				strictRun(t, 2, cmd, flag)
			}
		})
	}
}

package cli

import (
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"

	"github.com/Anonyfox/lfm/internal/compile"
	"github.com/Anonyfox/lfm/internal/diagnostic"
	"github.com/Anonyfox/lfm/internal/scaffold"
	"github.com/Anonyfox/lfm/internal/serve"
	"github.com/Anonyfox/lfm/internal/skills"
	"github.com/Anonyfox/lfm/internal/term"
)

var initCommand = command{
	name:    "init",
	args:    "[directory]",
	summary: "Create a new project that compiles cleanly",
	details: `
Writes the starter files into the directory (default: the current one),
creating it when needed. Unrelated files may exist; if any starter file is
already there, nothing is written at all. Then run 'lfm skills install' in
it so your agent has the process skills. What the page sells (a book,
printable, spreadsheet, documents or decks) is added later as a folder in
deliverables/; its skill, such as 'lfm skills deck', shows how.`,
	run: func(_ context.Context, env Env, p parsed) error {
		dir, err := p.directory("init")
		if err != nil {
			return err
		}
		created, err := scaffold.Create(dir)
		if err != nil {
			return err
		}
		s := term.For(env.Stdout)
		fmt.Fprintf(env.Stdout, "%s created %s\n", s.Bold(s.Green("✓")), s.Bold(dir))
		for _, name := range created {
			fmt.Fprintf(env.Stdout, "  %s\n", s.Dim(name))
		}
		fmt.Fprintln(env.Stdout, "\nNext:")
		if dir != "." {
			fmt.Fprintf(env.Stdout, "  %s\n", s.Bold("cd "+quote(dir)))
		}
		fmt.Fprintf(env.Stdout, "  %s  %s\n", s.Bold("lfm skills install"), s.Dim("the process skills for your agent"))
		fmt.Fprintf(env.Stdout, "  %s         %s\n", s.Bold("lfm compile"), s.Dim("findings and the next step, after every change"))
		fmt.Fprintf(env.Stdout, "  %s    %s\n", s.Bold("lfm serve --open"), s.Dim("optional live preview in the browser"))
		fmt.Fprintln(env.Stdout, "Set language in lfm.json to the buyers' language; a page starts with research.")
		return nil
	},
}

var compileCommand = command{
	name:    "compile",
	args:    "[directory] [--release] [--validate] [--browser-jobs N] [--strict-warnings] [--json]",
	summary: "Check the project and build output/",
	details: `
Runs every check and replaces output/ only when no errors remain; warnings
explain improvements without blocking. --release builds the shippable page: critical
CSS and prints, with low-priority Chrome only on cache misses, never Lighthouse.
--validate implies --release and adds Lighthouse, browser audits and layout checks
for opt-in proof/QA runs. Browser work is serialized
box-wide and runs at low priority on Linux. --browser-jobs defaults to 2
(LFM_BROWSER_JOBS), with a minimum of 1. Missing validation tools are reported, never installed.

Every deliverable in deliverables/ (book, printable, spreadsheet, document,
deck, and a bundle of them) is built too: its files and download page go to
output/<path>/, and with a listing.md its store packages to distribution/.
--release prints PDFs and listing images; later compiles reuse them
while nothing changed.
HTML social cards render on a content-cache miss in every mode.

Chrome and Lighthouse use LFM_CHROME / LFM_LIGHTHOUSE first, then PATH,
standard installs and npm global bin (also node_modules/.bin for Lighthouse).
Run lfm doctor to report the resolved executable paths.

The report ends with the next step: the missing phase (research, design,
implementation, or a deliverable's), the findings to resolve, the release
review, or deploy; it names the skill that covers it. Compile never writes skills;
after an upgrade, run the printed lfm skills install command to update them.
--json prints the same result, findings and next step as one JSON object.
Exit status: 0 on success; 1 for errors or a missing project; 2 for a mistake
in the command line. With --strict-warnings, warnings exit 1 after writing output/.`,
	flags: []flagSpec{
		{name: "release", usage: "build critical CSS and prints; cached outputs need no Chrome, never Lighthouse"},
		{name: "validate", usage: "add Lighthouse, browser audits and layout checks for proof/QA; implies --release"},
		strictWarningsFlag,
		{name: "browser-jobs", value: true, usage: "maximum concurrent browser jobs (default 2; LFM_BROWSER_JOBS)"},
		{name: "json", usage: "print the result as JSON instead of the report"},
	},
	run: func(ctx context.Context, env Env, p parsed) error {
		dir, err := p.directory("compile")
		if err != nil {
			return err
		}
		s := term.For(env.Stdout)
		wait := waiting(env.Stdout, s)
		if p.has("json") {
			wait = waiting(env.Stderr, term.For(env.Stderr))
		}
		jobs := 2
		value := os.Getenv("LFM_BROWSER_JOBS")
		if p.has("browser-jobs") {
			value = p.flags["browser-jobs"]
		}
		if value != "" || p.has("browser-jobs") {
			var parseErr error
			jobs, parseErr = strconv.Atoi(value)
			if parseErr != nil || jobs < 1 {
				return usageError("--browser-jobs must be an integer of at least 1")
			}
		}
		result, err := compile.Compile(ctx, dir, compile.Options{Publish: true, Release: p.has("release"), Validate: p.has("validate"), BrowserJobs: jobs, Waiting: wait})
		if result.Root == "" || errors.Is(err, context.Canceled) {
			// Nothing was compiled: no project there, or Ctrl-C.
			if p.has("json") && err != nil && !errors.Is(err, context.Canceled) {
				if jerr := printJSONError(env.Stdout, err, p.has("strict-warnings")); jerr != nil {
					return jerr
				}
				fmt.Fprintf(env.Stderr, "lfm: %v\n", err)
				return errReported
			}
			return err
		}
		data := skills.NewData(env.Build.Version)
		installed := skills.Find(result.Root, data)
		next := nextStep(result, err, installed)
		strict := p.has("strict-warnings")
		strictFailed := err == nil && strictWarningsFailed(strict, result.Errors(), result.Warnings())
		if strictFailed {
			next.Phase, next.Do, next.Skill = "review", strictWarningsNext, ""
		}
		// JSON always carries the notice; human compile prints it once per
		// version and folder. Stamp either way so a later human run stays quiet.
		shown := outdatedNotes(result.Root, installed, func(folder string) bool {
			return firstSkillNotice(folder, data.Version)
		})
		if p.has("json") {
			shown = outdatedNotes(result.Root, installed, nil)
		}
		next.Notes = append(shown, next.Notes...)
		if p.has("json") {
			if jerr := printJSON(env.Stdout, result, next, installed, strict); jerr != nil {
				return jerr
			}
		} else {
			renderResult(env.Stdout, s, result, err)
			if strictFailed {
				renderStrictWarnings(env.Stdout, result.Warnings())
			}
			renderNext(env.Stdout, s, next)
		}
		if err != nil || strictFailed {
			return errReported
		}
		return nil
	},
}

var serveCommand = command{
	name:    "serve",
	args:    "[directory] [--port 8080] [--open]",
	summary: "Preview the page and recompile on every save",
	details: `
Serves the compiled page on 127.0.0.1 and reloads the browser after each
change. A failed compile shows its findings in the browser and keeps the last
good page. A busy default port falls back to a free one; --port 0 picks one.
A deliverable's download page is served at its unlisted path, as deployed.`,
	flags: []flagSpec{
		{name: "port", value: true, usage: "port to listen on (default 8080)"},
		{name: "open", usage: "open the preview in the default browser"},
	},
	run: func(ctx context.Context, env Env, p parsed) error {
		dir, err := p.directory("serve")
		if err != nil {
			return err
		}
		port := 8080
		if value, ok := p.flags["port"]; ok {
			if port, err = strconv.Atoi(value); err != nil || port < 0 || port > 65535 {
				return usageError("--port needs a number between 0 and 65535, got %q", value)
			}
		}
		s := term.For(env.Stdout)
		return serve.Serve(ctx, dir, serve.Options{
			Port: port, ExplicitPort: p.has("port"), Open: p.has("open"), Log: env.Stdout,
			Waiting: waiting(env.Stdout, s),
			OnBuild: func(r compile.Result, err error) { renderResult(env.Stdout, s, r, err); fmt.Fprintln(env.Stdout) },
		})
	},
}

var rulesCommand = command{
	name:    "rules",
	args:    "[rule or family]",
	summary: "List every check, or explain one",
	details: `
Every rule runs on every compile; release.* and lighthouse.* findings
need --validate, or cached results from --release. Projects can change a rule's level in
lfm.json under build.validation.rules, e.g. {"design.mono": "off"}.
Levels are off, warn and error; required rules always stay errors.`,
	run: func(_ context.Context, env Env, p parsed) error {
		if len(p.args) > 1 {
			return usageError("lfm rules takes at most one rule or family")
		}
		filter := ""
		if len(p.args) == 1 {
			filter = p.args[0]
		}
		return printRules(env.Stdout, filter)
	},
}

func printRules(w io.Writer, filter string) error {
	s := term.For(w)
	catalog := compile.Rules()
	for _, rule := range catalog {
		if rule.ID == filter {
			printRule(w, s, rule, rule.ID)
			return nil
		}
	}
	if filter != "lighthouse.*" && diagnostic.DynamicRule(filter) {
		// Concrete Lighthouse audit IDs come from the installed tool; they
		// share the family's help and accept their own exact override.
		for _, rule := range catalog {
			if rule.ID == "lighthouse.*" {
				printRule(w, s, rule, filter)
				return nil
			}
		}
	}
	families := map[string][]diagnostic.RuleInfo{}
	for _, rule := range catalog {
		family, _, _ := strings.Cut(rule.ID, ".")
		if filter == "" || filter == family {
			families[family] = append(families[family], rule)
		}
	}
	if len(families) == 0 {
		var known []string
		seen := map[string]bool{}
		for _, rule := range catalog {
			family, _, _ := strings.Cut(rule.ID, ".")
			known = append(known, rule.ID)
			if !seen[family] {
				seen[family] = true
				known = append(known, family)
			}
		}
		return usageError("no rule or family named %q.%s Run 'lfm rules' for the list.", filter, term.DidYouMean(filter, known))
	}
	names := make([]string, 0, len(families))
	for family := range families {
		names = append(names, family)
	}
	sort.Strings(names)
	for i, family := range names {
		if i > 0 {
			fmt.Fprintln(w)
		}
		fmt.Fprintln(w, s.Bold(family))
		for _, rule := range families[family] {
			marker := " "
			if rule.Required {
				marker = s.Red("•")
			}
			// Summaries wrap under their own column so IDs stay scannable.
			summary := term.Wrap(rule.Summary, term.Width-31, strings.Repeat(" ", 31))
			fmt.Fprintf(w, "  %s %s %s\n", marker, term.Pad(rule.ID, 26), s.Dim(summary))
		}
	}
	fmt.Fprintf(w, "\n%s required: always an error.  'lfm rules <id>' explains one rule.\n", s.Red("•"))
	return nil
}

// printRule explains one rule: what it checks, why and how to resolve it,
// then whether and how a project can change its level. id differs from
// rule.ID only for a concrete lighthouse.<audit-id>.
func printRule(w io.Writer, s term.Style, rule diagnostic.RuleInfo, id string) {
	fmt.Fprintf(w, "%s\n%s\n\n%s\n\n", s.Bold(id), term.Wrap(rule.Summary, term.Width, ""), term.Wrap(rule.Help, term.Width, ""))
	if rule.Project != "" {
		fmt.Fprintf(w, "Needs an lfm project (%s); lfm check skips it unless --project supplies the context.\n", rule.Project)
	}
	if rule.Required {
		fmt.Fprintln(w, "Required: yes. It always blocks the compile and cannot be turned off.")
		return
	}
	fmt.Fprintf(w, "Required: no. Change its level (off, warn or error) in lfm.json:\n\n  \"build\": {\"validation\": {\"rules\": {%q: \"off\"}}}\n", id)
}

// quote makes a path safe to paste into a POSIX shell.
func quote(path string) string {
	path = filepath.Clean(path)
	for _, r := range path {
		if !(r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' || r >= '0' && r <= '9' || strings.ContainsRune("._/-", r)) {
			return "'" + strings.ReplaceAll(path, "'", `'\''`) + "'"
		}
	}
	return path
}

// waiting announces that another compile of the project holds the lock.
func waiting(w io.Writer, s term.Style) func() {
	return func() { fmt.Fprintln(w, s.Dim("waiting for another compile of this project to finish…")) }
}

package cli

import (
	"fmt"
	"io"
	"path"
	"path/filepath"
	"sort"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/Anonyfox/lfm/internal/book"
	"github.com/Anonyfox/lfm/internal/bundle"
	"github.com/Anonyfox/lfm/internal/compile"
	"github.com/Anonyfox/lfm/internal/concept"
	"github.com/Anonyfox/lfm/internal/deck"
	"github.com/Anonyfox/lfm/internal/diagnostic"
	"github.com/Anonyfox/lfm/internal/document"
	"github.com/Anonyfox/lfm/internal/printable"
	"github.com/Anonyfox/lfm/internal/release"
	"github.com/Anonyfox/lfm/internal/research"
	"github.com/Anonyfox/lfm/internal/spreadsheet"
	"github.com/Anonyfox/lfm/internal/term"
)

// renderDiagnostics prints findings most severe first:
//
//	warning  design.eyebrows  page <p>
//	         Small tracked uppercase label directly above a heading.
//	         fix: Delete the label or merge its information into the heading.
func renderDiagnostics(w io.Writer, s term.Style, issues []diagnostic.Diagnostic) {
	const indent = "         "
	for _, d := range issues {
		label := s.Bold(s.Yellow("warning"))
		if d.Severity == diagnostic.Error {
			label = s.Bold(s.Red("error  "))
		}
		header := label + "  " + s.Cyan(d.Rule)
		if at := where(d); at != "" {
			header += "  " + s.Dim(at)
		}
		fmt.Fprintln(w, header)
		message := d.Message
		if d.Path != "" && !strings.Contains(message, d.Path) {
			message = d.Path + ": " + message
		}
		fmt.Fprintln(w, indent+term.Wrap(message, term.Width-len(indent), indent))
		if d.Hint != "" {
			fmt.Fprintln(w, indent+s.Green("fix: ")+term.Wrap(d.Hint, term.Width-len(indent)-5, indent+"     "))
		}
		for _, r := range d.Related {
			fmt.Fprintln(w, indent+s.Dim("see "+position(r)))
		}
	}
}

// where names a finding's location in authoring terms. Positions inside the
// compiled page mean little to an author, so those show the element instead.
func where(d diagnostic.Diagnostic) string {
	element := ""
	if d.Element != "" {
		element = "<" + d.Element + ">"
	}
	switch d.Location.File {
	case "", "index.html":
		if element == "" {
			return "page"
		}
		return "page " + element
	case "rendered-template.html":
		return strings.TrimSpace("rendered template, line " + fmt.Sprint(d.Location.Line) + " " + element)
	}
	return strings.TrimSpace(position(d.Location) + " " + element)
}

func position(l diagnostic.Location) string {
	if l.Line == 0 {
		return l.File
	}
	return fmt.Sprintf("%s:%d:%d", l.File, l.Line, l.Column)
}

// renderResult prints a whole compile: findings, then what was produced.
func renderResult(w io.Writer, s term.Style, r compile.Result, err error) {
	if r.Validation != nil && len(r.Validation.Diagnostics) > 0 {
		defer fmt.Fprintln(w, s.Dim("'lfm rules <id>' explains any rule above."))
	}
	if r.Validation != nil {
		renderDiagnostics(w, s, r.Validation.Diagnostics)
		if len(r.Validation.Diagnostics) > 0 {
			fmt.Fprintln(w)
		}
	}
	name := filepath.Base(r.Root)
	if err != nil {
		counts := findings(r)
		if counts == "" {
			counts = "it could not finish"
		}
		fmt.Fprintf(w, "%s %s failed: %s; %s/ unchanged\n", s.Bold(s.Red("✗")), s.Bold(name), counts, "output")
		return
	}
	verb := "compiled"
	if r.Published {
		verb += " → output/"
	}
	line := fmt.Sprintf("%s %s %s in %s", s.Bold(s.Green("✓")), s.Bold(name), verb, term.Duration(r.Duration))
	if counts := findings(r); counts != "" {
		line += ", " + counts
	}
	fmt.Fprintln(w, line)
	renderFiles(w, s, r)
	if !r.PageNeeded() {
		fmt.Fprintln(w, "  page         starter, not audited (sold in shops)")
	}
	if len(r.SocialMeta) > 0 {
		fmt.Fprintf(w, "  %s added sharing defaults: %s\n", term.Pad("sharing", 12), strings.Join(r.SocialMeta, ", "))
	}
	renderBook(w, s, r.Book, r.Files)
	renderPrintable(w, s, r.Printable)
	renderBundle(w, s, r.Bundle)
	renderSpreadsheet(w, s, r.Spreadsheet)
	renderDocument(w, s, r.Document)
	renderDeck(w, s, r.Deck)
	renderResearch(w, s, r.Research)
	renderConcept(w, s, r.Concept)
	renderRelease(w, s, r.Release)
	if len(r.Optional) > 0 {
		fmt.Fprintf(w, "  %s %s\n", term.Pad("optional", 12), s.Dim(term.Wrap("not installed, and not needed: "+strings.Join(r.Optional, "; "), term.Width-15, strings.Repeat(" ", 15))))
	}
}

var strictWarningsFlag = flagSpec{name: "strict-warnings", usage: "exit 1 when the report contains warnings"}

const strictWarningsNext = "fix the warnings above; --strict-warnings treats warnings as failures."

func strictWarningsFailed(enabled bool, errors, warnings int) bool {
	return enabled && errors == 0 && warnings > 0
}

func renderStrictWarnings(w io.Writer, warnings int) {
	fmt.Fprintf(w, "strict: %d warning(s) fail this run (--strict-warnings)\n", warnings)
}

func findings(r compile.Result) string {
	var parts []string
	if n := r.Errors(); n > 0 {
		parts = append(parts, term.Plural(n, "error"))
	}
	if n := r.Warnings(); n > 0 {
		parts = append(parts, term.Plural(n, "warning"))
	}
	return strings.Join(parts, ", ")
}

func renderFiles(w io.Writer, s term.Style, r compile.Result) {
	var page compile.File
	var assets []compile.File
	total := 0
	for _, f := range r.Files {
		if f.Name == "index.html" {
			page = f
			continue
		}
		if strings.Contains(f.Name, "/") {
			continue // deliverables, listed by their own line
		}
		assets = append(assets, f)
		total += f.Bytes
	}
	detail := ""
	if c := r.Cost; c != nil {
		detail = fmt.Sprintf("%s gzip · CSS %s · JS %s", term.Bytes(c.GzipBytes), term.Bytes(c.CSSBytes), term.Bytes(c.JSBytes))
	}
	fmt.Fprintf(w, "  %s %s  %s\n", term.Pad("index.html", 12), term.Pad(term.Bytes(page.Bytes), 10), s.Dim(detail))
	if len(assets) == 0 {
		return
	}
	sort.Slice(assets, func(i, j int) bool { return assets[i].Bytes > assets[j].Bytes })
	var names []string
	for i, f := range assets {
		if i == 3 {
			names = append(names, fmt.Sprintf("+%d more", len(assets)-3))
			break
		}
		names = append(names, f.Name)
	}
	fmt.Fprintf(w, "  %s %s  %s\n", term.Pad(term.Plural(len(assets), "asset"), 12), term.Pad(term.Bytes(total), 10), s.Dim(strings.Join(names, ", ")))
	for _, external := range r.External {
		fmt.Fprintf(w, "  %s %s\n", term.Pad("external", 12), s.Dim(external))
	}
}

func renderRelease(w io.Writer, s term.Style, r *release.Result) {
	if r == nil {
		return
	}
	printReuse := func(stage, when string) {
		if when == "" {
			return
		}
		if t, err := time.Parse(time.RFC3339, when); err == nil {
			when = t.Local().Format("2006-01-02 15:04")
		}
		fmt.Fprintf(w, "  %s %s reused from %s because the build did not change\n", term.Pad("release", 12), stage, when)
	}
	printReuse("optimization", r.OptimizationReused)
	if r.Applied {
		fmt.Fprintf(w, "  %s critical CSS %s of %s blocks rendering; the rest loads after\n", term.Pad("release", 12), term.Bytes(r.CriticalBytes), term.Bytes(r.OriginalBytes))
	} else if r.Reason != "" {
		fmt.Fprintf(w, "  %s %s\n", term.Pad("release", 12), s.Dim(r.Reason))
	}
	if r.LazyImages > 0 || r.PriorityImage != "" {
		var parts []string
		if r.LazyImages > 0 {
			verb := " load lazily"
			if r.LazyImages == 1 {
				verb = " loads lazily"
			}
			parts = append(parts, term.Plural(r.LazyImages, "image")+" below the first screen"+verb)
		}
		if r.PriorityImage != "" {
			parts = append(parts, path.Base(r.PriorityImage)+" is fetched first")
		}
		fmt.Fprintf(w, "  %s %s\n", term.Pad("images", 12), strings.Join(parts, "; "))
	}
	if r.Audit == nil {
		return
	}
	printReuse("audit", r.Audit.Reused)
	if d := r.Audit.Delivery; d.TextBytes > 0 {
		line := fmt.Sprintf("measured as hosts send it, text compressed: %s instead of %s", term.Bytes(d.CompressedBytes), term.Bytes(d.TextBytes))
		if d.UncompressedMS >= 100 {
			line += fmt.Sprintf("; uncompressed adds about %s on a phone", term.Duration(time.Duration(d.UncompressedMS)*time.Millisecond))
		}
		fmt.Fprintf(w, "  %s %s\n", term.Pad("host", 12), line)
	}
	if rt := r.Audit.Runtime; rt != nil && rt.Status == "ok" {
		fmt.Fprintf(w, "  %s %s, %s in %s\n", term.Pad("browser", 12), rt.Chrome, term.Plural(len(rt.Problems), "runtime problem"), term.Duration(time.Duration(rt.DurationMS)*time.Millisecond))
	}
	if rt := r.Audit.Runtime; rt != nil && rt.Layout != nil && rt.Layout.Count > 0 {
		l := rt.Layout
		line := term.Plural(l.Count, "screenshot")
		switch {
		case !l.Previous:
		case len(l.Changed) == 0:
			line += ", none changed since the last run"
		case len(l.Changed) <= 8:
			line += fmt.Sprintf(", %d changed since the last run: %s", len(l.Changed), strings.Join(l.Changed, " "))
		default:
			line += fmt.Sprintf(", %d changed since the last run", len(l.Changed))
		}
		if len(rt.Problems) > 0 {
			line += " (the page threw errors on load; frames may show a broken state)"
		}
		fmt.Fprintf(w, "  %s %s\n", term.Pad("frames", 12), line)
		if l.Frames != "" {
			fmt.Fprintf(w, "  %s %s\n", term.Pad("", 12), s.Dim(l.Frames))
		}
	}
	if lh := r.Audit.Lighthouse; lh != nil && lh.Status == "ok" {
		fmt.Fprintf(w, "  %s performance %s · accessibility %s · best practices %s · SEO %s\n", term.Pad("lighthouse", 12),
			score(lh.Scores["performance"]), score(lh.Scores["accessibility"]), score(lh.Scores["best-practices"]), score(lh.Scores["seo"]))
		fmt.Fprintf(w, "  %s LCP %s · TBT %s · CLS %s · %s\n", term.Pad("", 12), metric(lh.Metrics["largest-contentful-paint"]), metric(lh.Metrics["total-blocking-time"]), metric(lh.Metrics["cumulative-layout-shift"]), term.Plural(len(lh.Findings), "open audit"))
		if lh.Runs > 0 {
			fmt.Fprintf(w, "  %s %s\n", term.Pad("", 12), term.Plural(lh.Runs, "Lighthouse run"))
		}
		for _, group := range [][]release.AuditFinding{lh.Info, lh.ThirdParty} {
			for _, f := range group {
				fmt.Fprintf(w, "  info %s: %s\n", f.Title, f.Value)
				for _, sample := range f.Samples {
					fmt.Fprintf(w, "    %s\n", sample)
				}
			}
		}
		var titles []string
		for _, f := range lh.Host {
			if f.Title != "" {
				titles = append(titles, lowerFirst(f.Title))
			}
		}
		if len(titles) > 0 {
			fmt.Fprintf(w, "  %s %s\n", term.Pad("", 12), s.Dim(term.Wrap("set on your host, not the page: "+strings.Join(titles, "; "), term.Width-15, strings.Repeat(" ", 15))))
		}
		if lh.Report != "" {
			fmt.Fprintf(w, "  %s %s\n", term.Pad("", 12), s.Dim("full report: "+lh.Report))
		}
	}
}

// metric is a Lighthouse metric's display value, or a dash for one the run
// could not measure, such as LCP on a page without a contentful paint.
func metric(value string) string {
	if value == "" {
		return "–"
	}
	return value
}

// lowerFirst lowers a title's first letter to continue a sentence with it.
func lowerFirst(title string) string {
	r, size := utf8.DecodeRuneInString(title)
	return string(unicode.ToLower(r)) + title[size:]
}

func score(n *int) string {
	if n == nil {
		return "–"
	}
	return fmt.Sprint(*n)
}

// renderResearch summarizes the evidence the page stands on.
func renderResearch(w io.Writer, s term.Style, r research.Summary) {
	if r.Empty() && len(r.Shortfalls) == 0 {
		return
	}
	line := fmt.Sprintf("%s · %s · %s", term.Plural(r.Voices, "voice"), term.Plural(len(r.Platforms), "platform"), term.Plural(r.Peers, "peer"))
	if !r.Latest.IsZero() {
		line += " · latest batch " + r.Latest.Format(time.DateOnly)
	}
	fmt.Fprintf(w, "  %s %s\n", term.Pad("research", 12), line)
	var detail []string
	for _, text := range r.Shortfalls {
		detail = append(detail, "shortfall: "+text)
	}
	for i, p := range r.Platforms {
		if i == 3 {
			detail = append(detail, fmt.Sprintf("+%d more", len(r.Platforms)-3))
			break
		}
		detail = append(detail, fmt.Sprintf("%s %d%%", p.Name, 100*p.N/r.Voices))
	}
	if r.Dated > 0 {
		span := r.Oldest.Format("2006")
		if newest := r.Newest.Format("2006"); newest != span {
			span += " to " + newest
		}
		detail = append(detail, fmt.Sprintf("posted %s, %d%% within a year", span, 100*r.Recent/r.Dated))
	}
	if len(detail) > 0 {
		fmt.Fprintf(w, "  %s %s\n", term.Pad("", 12), s.Dim(strings.Join(detail, " · ")))
	}
}

// renderConcept summarizes the decisions the page is held to.
// directionName shortens a chosen direction to its name: the part before the
// first colon or dash, without citations, at most 60 characters.
func directionName(direction string) string {
	name := concept.StripCitations(direction)
	for _, sep := range []string{": ", " — ", " – ", " - "} {
		if head, _, ok := strings.Cut(name, sep); ok && head != "" {
			name = head
			break
		}
	}
	if r := []rune(name); len(r) > 60 {
		name = string(r[:59]) + "…"
	}
	return name
}

func renderConcept(w io.Writer, s term.Style, c concept.Summary) {
	if !c.Present {
		return
	}
	chosen := directionName(c.Chosen)
	if chosen == "" {
		chosen = "no direction chosen yet"
	}
	if c.Open > 0 {
		chosen += s.Dim(" · " + term.Plural(c.Open, "open question"))
	}
	fmt.Fprintf(w, "  %s %s\n", term.Pad("concept", 12), chosen)
	fmt.Fprintf(w, "  %s %s\n", term.Pad("", 12), s.Dim(fmt.Sprintf("cites %s from %s and %s · %s · %s · %s",
		term.Plural(c.Voices, "voice"), term.Plural(c.Platforms, "platform"), term.Plural(c.Peers, "peer"),
		term.Plural(c.Colors, "color"), term.Plural(c.Faces, "typeface"), term.Plural(c.Imagery, "planned image"))))
}

// renderBook summarizes the book deliverable: progress while it is written,
// its files once built, and where buyers download it.
func renderBook(w io.Writer, s term.Style, b *book.Summary, files []compile.File) {
	if b == nil {
		return
	}
	if !b.Concept {
		fmt.Fprintf(w, "  %s %s\n", term.Pad("book", 12), s.Dim("no deliverables/book/concept.md yet"))
		return
	}
	title := b.Title
	if title == "" {
		title = "untitled"
	}
	if b.Kind == "fiction" {
		title += " · fiction"
	}
	chapters := "chapters"
	if len(b.Chapters) == 1 {
		chapters = "chapter"
	}
	line := fmt.Sprintf("%s · %d %s: %d written, %d planned · %s of %s words", title, len(b.Chapters), chapters, b.Written, b.Planned, groupDigits(b.Words), groupDigits(b.Target)) + sellNote(b.Sell)
	fmt.Fprintf(w, "  %s %s\n", term.Pad("book", 12), line)
	var built []string
	seen := map[string]bool{} // a bundle's download folder holds the same files
	for _, f := range files {
		for _, name := range b.Files {
			if strings.HasSuffix(f.Name, "/"+name) && !seen[name] {
				seen[name] = true
				built = append(built, strings.ToUpper(strings.TrimPrefix(path.Ext(name), "."))+" "+term.Bytes(f.Bytes))
			}
		}
	}
	detail := "presale: the download page says the copy is being written"
	if b.URL == "" {
		detail = "not built until every chapter is written"
	}
	if len(built) > 0 {
		detail = strings.Join(built, ", ")
	}
	if b.Sell == "shops" && len(b.Files) > 0 {
		var written []string
		for _, name := range b.Files {
			written = append(written, strings.ToUpper(strings.TrimPrefix(path.Ext(name), "."))+" "+term.Bytes(b.Sizes[name]))
		}
		detail = strings.Join(written, ", ") + " → distribution/book/"
	}
	if b.Blocker != "" {
		detail = b.Blocker
	}
	if b.Preview != "" {
		detail = "preview EPUB → " + b.Preview
	}
	if b.Pending {
		detail += " · the paperback prints with --release"
	}
	if b.Layout != "" {
		detail += " · " + b.Layout
	}
	if b.URL != "" {
		detail += " · " + b.URL
	}
	fmt.Fprintf(w, "  %s %s\n", term.Pad("", 12), s.Dim(detail))
	renderStores(w, s, "book", b.Channels, 0)
}

// renderPrintable summarizes the printable deliverable: what is planned and
// rendered, what printed, and the store packages.
func renderPrintable(w io.Writer, s term.Style, pr *printable.Summary) {
	if pr == nil {
		return
	}
	switch {
	case !pr.Concept:
		fmt.Fprintf(w, "  %s %s\n", term.Pad("printable", 12), s.Dim("no deliverables/printable/concept.md yet"))
		return
	case !pr.Template:
		fmt.Fprintf(w, "  %s %s\n", term.Pad("printable", 12), s.Dim(pr.Name+" · no printable.html.tmpl yet"))
		return
	}
	line := fmt.Sprintf("%s · %s · %s", pr.Name, term.Plural(len(pr.Editions), "edition"), term.Plural(pr.Pages, "page"))
	if pr.Links > 0 {
		line += " · " + term.Plural(pr.Links, "link")
	}
	line += sellNote(pr.Sell)
	fmt.Fprintf(w, "  %s %s\n", term.Pad("printable", 12), line)
	detail := strings.Join(pr.Editions, ", ")
	switch {
	case len(pr.Files) > 0:
		detail = term.Plural(len(pr.Files), "PDF")
	case pr.Pending:
		detail += " · the PDFs print with --release"
	}
	if pr.Layout != "" {
		detail += " · " + pr.Layout
	}
	if pr.URL != "" {
		detail += " · " + pr.URL
	}
	fmt.Fprintf(w, "  %s %s\n", term.Pad("", 12), s.Dim(detail))
	renderStores(w, s, "printable", pr.Channels, pr.Images)
}

// sellNote marks a unit that does not sell through the page's checkout.
func sellNote(sell string) string {
	switch sell {
	case "shops":
		return " · sold in shops"
	case "bundle":
		return " · sold in the bundle"
	}
	return ""
}

// renderSpreadsheet summarizes the spreadsheet: what is built and checked,
// the Google Sheets masters, and the shop packages.
func renderSpreadsheet(w io.Writer, s term.Style, sp *spreadsheet.Summary) {
	if sp == nil {
		return
	}
	switch {
	case !sp.Concept && !sp.Workbook:
		fmt.Fprintf(w, "  %s %s\n", term.Pad("spreadsheet", 12), s.Dim("no deliverables/spreadsheet/concept.md yet"))
		return
	case !sp.Workbook:
		fmt.Fprintf(w, "  %s %s\n", term.Pad("spreadsheet", 12), s.Dim(sp.Name+" · no workbook.json yet"))
		return
	}
	line := fmt.Sprintf("%s · %s · %s · %s", sp.Name, term.Plural(len(sp.Editions), "edition"), term.Plural(sp.Sheets, "tab"), term.Plural(sp.Formulas, "formula"))
	fmt.Fprintf(w, "  %s %s\n", term.Pad("spreadsheet", 12), line+sellNote(sp.Sell))
	detail := fmt.Sprintf("computed with %s data · %s", strings.Join(sp.Checked, " and "), term.Plural(len(sp.Files), "file"))
	if sp.Compat != "" {
		detail += " · " + sp.Compat
	}
	if sp.Pending {
		detail += " · the start PDFs and images render with --release"
	}
	detail += fmt.Sprintf(" · %d of %d Google Sheets linked", sp.Linked, len(sp.Files))
	if sp.URL != "" {
		detail += " · " + sp.URL
	}
	fmt.Fprintf(w, "  %s %s\n", term.Pad("", 12), s.Dim(detail))
	renderStores(w, s, "spreadsheet", sp.Channels, sp.Images)
}

// renderDocument summarizes the document set: what is built and printed,
// the editions and where it goes.
func renderDocument(w io.Writer, s term.Style, d *document.Summary) {
	if d == nil {
		return
	}
	switch {
	case !d.Concept && d.Documents == 0:
		fmt.Fprintf(w, "  %s %s\n", term.Pad("documents", 12), s.Dim("no deliverables/document/concept.md yet"))
		return
	case d.Documents == 0:
		fmt.Fprintf(w, "  %s %s\n", term.Pad("documents", 12), s.Dim(d.Name+" · no documents yet"))
		return
	}
	line := fmt.Sprintf("%s · %s · %s · %s", d.Name, term.Plural(d.Documents, "document"), fontsNote(d.Fonts), term.Plural(len(d.Editions), "edition"))
	fmt.Fprintf(w, "  %s %s\n", term.Pad("documents", 12), line+sellNote(d.Sell))
	detail := fmt.Sprintf("%s · %s to fill · %s", strings.Join(d.Editions, ", "), term.Plural(d.Fields, "field"), term.Plural(len(d.Files), "ZIP"))
	if d.Layout != "" {
		detail += " · " + d.Layout
	}
	if d.Pending {
		detail += " · the PDFs, guides and images print with --release"
	}
	if d.Linked > 0 {
		detail += fmt.Sprintf(" · %d Google Docs linked", d.Linked)
	}
	if d.URL != "" {
		detail += " · " + d.URL
	}
	fmt.Fprintf(w, "  %s %s\n", term.Pad("", 12), s.Dim(detail))
	renderStores(w, s, "document", d.Channels, d.Images)
}

// renderBundle summarizes the bundle and the deliverables it holds.
func renderBundle(w io.Writer, s term.Style, b *bundle.Summary) {
	if b == nil {
		return
	}
	line := b.Name + " · " + listed(b.Units) + sellNote(b.Sell)
	fmt.Fprintf(w, "  %s %s\n", term.Pad("bundle", 12), line)
	detail := term.Plural(len(b.Files), "file")
	if !b.Ready {
		detail = "waits until every unit is built"
	}
	if b.URL != "" {
		detail += " · " + b.URL
	}
	fmt.Fprintf(w, "  %s %s\n", term.Pad("", 12), s.Dim(detail))
	renderStores(w, s, "bundle", b.Channels, b.Images)
}

// groupDigits writes 12345 as "12,345".
func groupDigits(n int) string {
	s := fmt.Sprint(n)
	sign := ""
	if n < 0 {
		sign, s = "-", s[1:]
	}
	for i := len(s) - 3; i > 0; i -= 3 {
		s = s[:i] + "," + s[i:]
	}
	return sign + s
}

func renderDeck(w io.Writer, s term.Style, d *deck.Summary) {
	if d == nil {
		return
	}
	switch {
	case !d.Concept && d.Decks == 0:
		fmt.Fprintf(w, "  %s %s\n", term.Pad("decks", 12), s.Dim("no deliverables/deck/concept.md yet"))
		return
	case d.Decks == 0:
		fmt.Fprintf(w, "  %s %s\n", term.Pad("decks", 12), s.Dim(d.Name+" · no decks yet"))
		return
	}
	line := fmt.Sprintf("%s · %s, %s", d.Name, term.Plural(d.Decks, "deck"), term.Plural(d.Slides, "slide"))
	if d.Minutes > 0 {
		line += ", " + term.Plural(d.Minutes, "minute")
	}
	if d.Quizzes > 0 {
		line += ", " + term.Plural(d.Quizzes, "quiz question")
	}
	line += fmt.Sprintf(" · %s · %s", fontsNote(d.Fonts), term.Plural(len(d.Editions), "language"))
	fmt.Fprintf(w, "  %s %s\n", term.Pad("decks", 12), line+sellNote(d.Sell))
	detail := fmt.Sprintf("%s · %s", strings.Join(d.Editions, ", "), term.Plural(len(d.Files), "ZIP"))
	if d.Layout != "" {
		detail += " · " + d.Layout
	}
	if d.Pending {
		detail += " · the slide and notes PDFs, quiz sheets, guides and images print with --release"
	}
	if d.Linked > 0 {
		detail += fmt.Sprintf(" · %d Google Slides linked", d.Linked)
	}
	if d.URL != "" {
		detail += " · " + d.URL
	}
	fmt.Fprintf(w, "  %s %s\n", term.Pad("", 12), s.Dim(detail))
	renderStores(w, s, "deck", d.Channels, d.Images)
}

// listed joins names as prose: "deck", "deck and document", "a, b and c".
func listed(names []string) string {
	switch len(names) {
	case 0:
		return "no deliverables"
	case 1:
		return names[0]
	}
	return strings.Join(names[:len(names)-1], ", ") + " and " + names[len(names)-1]
}

// renderStores names a unit's shop package: its folder, how many channels
// and listing images it holds, and which channels.
func renderStores(w io.Writer, s term.Style, unit string, channels []string, images int) {
	if len(channels) == 0 {
		return
	}
	stores := "distribution/" + unit + "/ · " + term.Plural(len(channels), "channel")
	if images > 0 {
		stores += " · " + term.Plural(images, "listing image")
	}
	fmt.Fprintf(w, "  %s %s\n", term.Pad("stores", 12), stores)
	fmt.Fprintf(w, "  %s %s\n", term.Pad("", 12), s.Dim(strings.Join(channels, ", ")))
}

// fontsNote names the families a set is in.
func fontsNote(fonts []string) string {
	if len(fonts) == 0 {
		return "no fonts named yet"
	}
	return "in " + strings.Join(fonts, " and ")
}

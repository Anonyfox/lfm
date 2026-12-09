package diagnostic

import "strings"

// OperationalRules are emitted outside individual HTML/template checks.
// Lighthouse owns a versioned audit namespace, so its concrete IDs are dynamic.
func OperationalRules() []RuleInfo {
	return []RuleInfo{
		{ID: "release.validate", Summary: "Browser validation has run for these bytes", Help: "Since 0.2.1 this rule is no longer emitted. The ID remains valid for existing configuration overrides. Run lfm compile --validate for browser audits and layout checks."},
		{ID: "release.pending", Summary: "Every Chrome-made deliverable file is available", Help: "Since 0.2.1 this rule is no longer emitted. Releases render missing prints automatically. Run lfm compile --release to build shippable deliverables.", Required: true},
		{ID: "build.stale", Summary: "Built output matches the current source", Help: "With lfm check --project and no target, output/ is current if it matches either lfm compile or lfm compile --release from the current source while its release cache entry exists. This comparison never starts a browser. A stale baseline can hide recent source changes. Run lfm compile to rebuild the named files and check again."},
		{
			ID:       "build.failed",
			Summary:  "Reading inputs, bundling assets or writing output completed without an error",
			Help:     "Reported when the compile stops on an operational error such as an unreadable file, a path outside the project or an esbuild failure. Nothing is published and the previous output/ stays in place. Fix the named file, path or bundler error and compile again.",
			Required: true,
		},
		{
			ID:      "assets.hint",
			Summary: "Resource hints that point at local files the bundled page never uses",
			Help:    "A preload, prefetch or similar hint names a local resource that no retained stylesheet, script or element references, so the compiler removed it. A stale hint costs visitors a wasted request. Reference the resource where it is actually consumed, or delete the hint from the template.",
		},
		{
			ID:      "bundle.warning",
			Summary: "Warnings that esbuild reported while bundling scripts and styles",
			Help:    "esbuild accepted the source but flagged something suspicious, such as a duplicate object key, a comparison that is always false or CSS it could not parse. These usually point at a real bug in the shipped script or stylesheet. Fix the code at the named source location; turn the rule off only for a warning you have reviewed and accept.",
		},
		{
			ID:      "html.compaction",
			Summary: "Safe HTML compaction skipped, so the serialized HTML ships unminified",
			Help:    "The compactor found input it could not shrink without risk and kept the serialized HTML byte for byte. The page is still correct and fully checked, only slightly larger. This indicates a compactor limitation, so report the input as an lfm bug.",
		},
		{
			ID:      "release.critical",
			Summary: "Critical CSS splitting retained the complete blocking stylesheet",
			Help:    "With --release, unsupported stylesheet semantics, authored CSP, unavailable styling resources or an unstable first screen prevent safe critical splitting. The complete CSS stays blocking so the page can still publish safely. Fix the named cause and retry --release.",
		},
		{
			ID:       "release.css",
			Summary:  "The --release critical-CSS pass in headless Chrome finished",
			Help:     "With --release, lfm extracts critical CSS in Chrome when splitting applies. Extraction failure blocks publishing and preserves the previous output. Check Chrome startup and page rendering, then run lfm compile --release again.",
			Required: true,
		},
		{
			ID:      "release.browser",
			Summary: "A Chrome browser was available for the --release --validate checks",
			Help:    "--release --validate needs Chrome or Chromium for critical CSS, the runtime probe and Lighthouse; when none is found or navigation fails, the release cannot be verified. Release reports an error when Chrome or loopback sockets are unavailable. Install Chrome/Chromium on PATH or set LFM_CHROME; run outside the sandbox or allow local sockets.",
		},
		{
			ID:      "release.runtime",
			Summary: "Uncaught exceptions, console errors and failed requests on first page load",
			Help:    "With --release --validate, lfm loads the exact artifact in Chrome at phone size and records uncaught exceptions, console.error calls and HTTP responses of 400 or above. Each one is something visitors hit on arrival, such as a broken script or a missing generated file. Fix the named exception or asset reference; the probe covers initial navigation only, not later interactions.",
		},
		{
			ID:      "release.layout",
			Summary: "Every frame is legible and readable on phone and desktop, from the first screen down",
			Help:    "With --release --validate, lfm scrolls the page in Chrome by half a screen at a time at 390×844 (phone), 1280×680 and 1440×900, settles finite animations, pauses looping ones at their start and saves every frame; the report names the frames that changed since the last run. It warns when the first screen lacks a legible main heading or any link, button or field; when a stretch shows no legible text or image; when the page is wider than the screen; when a pinned layer covers text in every position; when text renders under 9 px; when text misses the WCAG contrast minimum on a flat, certain background; when a number breaks onto another line than its unit; when a web font fails to load or system fonts draw some of its text; loaded again with reduced motion requested, what still loops or moves for a second or more; and, loaded without JavaScript, a missing heading or less than half the words. These defects hide in chosen screenshots and are what visitors scroll through. Fix the named element, then read the changed frames.",
		},
		{
			ID:      "release.lighthouse",
			Summary: "Installed Lighthouse ran and produced a complete audit",
			Help:    "With --release --validate, lfm runs an installed Lighthouse against the artifact; this reports an error when a run fails, times out or returns incomplete JSON. A missing executable also reports an error because validation requires these measurements. Install it once with npm install -g lighthouse (or set LFM_LIGHTHOUSE) for performance, accessibility, best-practice and SEO scores, and check that the Node, Lighthouse and Chrome versions are compatible.",
		},
		{
			ID:      "lighthouse.*",
			Summary: "Findings from the installed Lighthouse audit, one rule per lighthouse.<audit-id>",
			Help:    "With --release --validate, scored audits below 100%, errors and metrics outside the mobile good thresholds become warnings named lighthouse.<audit-id>, with the audit's own guidance and sample elements. Zero-weight diagnostics and third-party resource rows are informational. Timing failures are remeasured up to three times using per-audit medians within two minutes; the full report retains the last run. These cold mobile measurements approximate first visits; follow the audit's hint and saved full report. Set \"lighthouse.*\" to change every audit's level at once; an exact lighthouse.<audit-id> override takes precedence.",
		},
		{
			ID:      "lighthouse.run",
			Summary: "Lighthouse run warnings and report or browser-profile cleanup problems",
			Help:    "Lighthouse completed but reported run warnings, or lfm could not save the full JSON report or remove the temporary Chrome profile. Scores may be less trustworthy and the detailed report may be missing. Read the warning, check the audit environment (disk space, temp directory, tool versions) and rerun --release --validate.",
		},
	}
}

func DynamicRule(id string) bool {
	name, ok := strings.CutPrefix(id, "lighthouse.")
	if !ok || name == "" {
		return false
	}
	if name == "*" {
		return true
	}
	for j, c := range name {
		if !(c >= 'a' && c <= 'z' || j > 0 && (c >= '0' && c <= '9' || c == '-')) {
			return false
		}
	}
	return true
}

func Level(id string, overrides map[string]Severity) Severity {
	if level := overrides[id]; level != "" {
		return level
	}
	if DynamicRule(id) {
		return overrides["lighthouse.*"]
	}
	return ""
}

// Apply makes lifecycle notices obey the same policy as normal quality rules.
// Required execution failures are never passed here as optional notices.
func Apply(issues []Diagnostic, overrides map[string]Severity) []Diagnostic {
	result := make([]Diagnostic, 0, len(issues))
	for _, issue := range issues {
		if level := Level(issue.Rule, overrides); level != "" {
			issue.Severity = level
		}
		if issue.Severity != Off {
			result = append(result, issue)
		}
	}
	return result
}

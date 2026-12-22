# C1 and C2 measurements

Use a quiet, dedicated machine with the pinned toolchains and native archives,
the test dependencies already built, Python 3.10+ and a local Chromium binary.
The 135-page fixture stays private. Pass the original site root, including
`lfm-root.json`. The runner creates a temporary copy and excludes old state and
published folders. The input must be a self-contained tree.

```sh
opam exec -- dune build
opam exec -- dune build --profile release --build-dir "$PWD/_build-release" bin/main.exe bench/budgets.exe
opam exec -- bench/targets "$SITE135" --browser "$CHROMIUM"
```

The private machine's nightly crontab can use the entry in `bench/targets.cron` with `LFM_CHECKOUT`,
`SITE135`, `CHROMIUM` and the toolchain PATH set in the job environment.
Run in a dedicated checkout with prebuilt native archives and the offline
Cargo cache, with home and state isolated from normal harnesses.

Each row reports five independent wall times as a median in ms, the range
of one-minute load averages and the lowest idle CPU fraction sampled before its
runs. By default the runner waits for at least 80% idle before a row, and again
before any sample that starts more than a second after the last check, and fails
if the machine stays busy for two minutes. A check pauses 0.35 s, long enough
for the CPU to slow down, so the samples of a command of a few milliseconds run
back to back after one check rather than each after its own. Use `--loaded`
for explicitly labelled diagnostics. No sample is dropped. Use `--only` to
repeat a group. If five actual Linux push durations are available, pass
`--ci MS MS MS MS MS`. CI job count and macOS trigger policy are workflow
properties. The local machine cannot time a hosted push.

- Cold removes state, output and distribution before each process. The
  unchanged command starts a new process after the last cold run, without
  dev. The real site must still report 5,840 findings. A scoped index run
  must score one page. Both fail verification by design.
- The standalone input, generated 150-page site and product sources come
  from `budgets.ml`. The local check reads the published standalone HTML.
  The dev row ends on an actual browser load of the edited text. Hook timing
  includes process launch and the answer, with Pre outside the interval.
  The first-error row also includes writing the edit and rebuilding.
- Product timings include process startup, verification and publication.
  Each Office case checks the file count, including ZIP contents. The book
  checks the paperback's 200 pages, the screen PDF and EPUB.
- Development measurements rebuild a disposable source copy with the native
  archives in place. The incremental edit changes one CLI implementation.
  The warm suite runs `dune test --force` in the built checkout.
- `dune build @bench` remains the push regression guard. On GitHub's slower
  processors, listed in `budgets.ml`, it reports a time over its limit without
  failing; the idle check and every other processor stay enforced. A star in the
  guard column marks a different workload. The page and site guards use the
  standalone and generated 150-page inputs. The product guards include the
  selling page and cover a two-edition binder, the untrimmed book, a
  two-edition spreadsheet, three documents in two editions and two decks.
  None of these larger thresholds replaces a C1 target.

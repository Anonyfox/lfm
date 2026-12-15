# fennec-hunt (vendored subset)

The inline-test layer of fennec-hunt (`~/projects/github.com/Anonyfox/fennec/hunt`, commit 844ef23):
the unit runtime, the property layer, the ppx rules and driver, and the dune `inline_tests` backend.
Libraries are private to this repository (no `public_name`).

Changes for lfm: a time budget per test (`LFM_TEST_BUDGET_MS`, default 50 ms; a test raises its own with
`[budget <n>ms: <reason>]` in its name; a test over budget runs once more and is judged by its faster
run, as one sample is noisy while every library's tests run at once), lean output (failures and a summary with the slowest tests;
`--verbose` lists every test), and no fennec environment variable. The production strip is keyed to
`LFM_DROP_TESTS` as well as `FENNEC_DROP_TESTS`.

The standalone driver also checks lfm's filesystem boundary before expanding
inline tests. This project-specific rule lives in `ppx/boundary.ml`.

Later: fennec-hunt's testing library will be published as its own opam package, and lfm switches to it.
Until then, changes here stay small and are offered back upstream.

# libxml2 2.15.4

XML Schema validation of Office parts (design 6.6, layer 3; `src/xsd.rs`, `src/xsd.c`), compiled into
lfm's native archive by `build.rs` with the `cc` crate. Nothing of the system's libxml2 is used, on any
platform, so the static Linux binary needs none.

- Source: https://download.gnome.org/sources/libxml2/2.15/libxml2-2.15.4.tar.xz (released 2026-09-01,
  the latest stable release on 2026-12-13).
- sha256 `98087fd181d9070724f3fbc65c7377db03038eb92bd882374daff44940138821`, matching the published
  `libxml2-2.15.4.sha256sum`.
- Licence: MIT, in `Copyright` (dict.c and list.c carry their own notices of the same terms).

## What is kept

Only what validation compiles: the core sources meson lists for every build, plus `pattern.c`,
`xmlregexp.c`, `xmlschemas.c` and `xmlschemastypes.c`; the headers those include, and the four
generated tables under `codegen/` they include. Everything else in the release (HTML, XPath, XInclude,
catalogs, HTTP, the reader and writer, RelaxNG, Schematron, modules, Python, the tools and tests) is
left out.

## Configuration, by hand

- `config.h`: what configure finds on macOS and on Linux with glibc (getentropy, `_Thread_local`,
  destructors). No path to `/etc` is ever read.
- `include/libxml/xmlversion.h`: generated from `xmlversion.h.in` with threads, schemas, regexps and
  patterns on and everything else off (no iconv or ICU: UTF-8 and UTF-16 only; no zlib or LZMA; no
  HTTP).

## lfm's patches

All are marked `lfm:` and are to be offered upstream.

- `xmlschemas.c`, `xmlSchemaParseNewDoc`: the schema parser context made for each imported or
  included document gets the caller's resource loader (`xmlSchemaSetResourceLoader`), as the context
  for the first document does. Without it, a schema imported by an imported schema is looked for on
  disk.
- `xmlschemastypes.c`, `xmlSchemaInitTypes`: validation calls it for every typed value, and it took
  the types mutex each time just to read that the types were made. Threads validating parts at once
  queued on it (about a third of a spreadsheet's validation time, 2026-12-18). The flag is now read
  with acquire order before the mutex is taken and set with release order after the last type is
  made, so once the types exist the call takes no lock.
- `xmlregexp.c`, `xmlFAComputesDeterminism`: the determinism check of a content model compared every
  pair of transitions out of a state, and asked both values of each pair again whether they hold a
  namespace part. A string atom now reads its value once (`strflags`). A state with 16 transitions
  or more takes `xmlFAIndexedDeterminism`: a plain atom (a string with no wildcard, not negated) can
  only conflict with a plain atom of the same value, found through a hash of values, and is still
  compared with every other earlier transition; the loop only ever sets flags, so the order of the
  pairs changes nothing. Compiling the xlsx set took 44% fewer cycles (2026-12-21). Checked against
  the original loop on every such state of the xlsx, docx and pptx sets: the same flags, result and
  last transition.
- `xmlschemas.c`, lazy content models (`xmlSchemaLfmSetLazy`, `schemasInternals.h`'s `lfmLazy` and
  `lfmSubstGroups`): a schema compiled with it builds a complex type's content model the first time a
  validator needs it (`xmlSchemaLfmContentModel`), not every type's in `xmlSchemaFixupComponents`.
  The Office sets hold thousands of types and a document uses a few dozen: the xlsx set compiles in
  14 ms where it took 28, docx in 9 (23), pptx in 10 (24) (2026-12-21). The model is the one the
  compile builds, from the same particles and the substitution groups the schema now keeps; one lock
  serialises the builds, and `xmlSchemaBuildContentModel` publishes a model with release order only
  once it is compiled and checked, so validators read it without the lock. libxml2's own behaviour
  (every model at compile time) stays the default. `src/xsd.rs` compiles every set both ways in its
  tests: eagerly, which fails on a model that does not build or is not deterministic, and lazily,
  judging valid and broken parts of each format alike from eight threads at once.

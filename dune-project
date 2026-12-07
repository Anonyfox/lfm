(lang dune 3.16)

(name lfm)

(generate_opam_files true)

(source
 (github Anonyfox/lfm))

(authors "Anonyfox")

(maintainers "Anonyfox")

(license MIT)

(package
 (name lfm)
 (synopsis "Compiles agent-built landing pages, sites and their deliverables, and refuses generic ones")
 (description
  "One binary that checks, compiles and serves pages and sites, builds the deliverables they sell, and blocks pages that are broken, slow, inaccessible, invisible to search or generic.")
 (depends
  (ocaml
   (>= 5.4))
  (eio
   (>= 1.3))
  (eio_main
   (>= 1.3))
  ; lfm check <url>: TLS in OCaml, with the operating system's root certificates.
  (tls-eio
   (>= 2.1))
  (ca-certs
   (>= 1.0))
  (mirage-crypto-rng
   (>= 2.1))
  ; The test ppx preprocesses every library (tests are stripped in release builds), so these are
  ; build dependencies, not test-only ones.
  (ppxlib
   (>= 0.36))
  (qcheck-core
   (>= 0.91))
  ; copy.machine's corpus generator (rewrite/train), a dev tool: Anonyfox's LLM SDK, never linked
  ; into lfm.
  (chatoyant :with-dev-setup)))

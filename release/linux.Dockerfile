# The toolchains for lfm's static Linux binaries (rewrite/design.md, section 10): Debian's glibc,
# linked fully static. Not musl: a Go c-archive reads argc and argv from the arguments libc passes to
# .init_array functions, which glibc passes and musl does not, so on musl it crashes at start-up
# (golang/go#13492). OCaml and the opam dependencies, Rust and Go at the versions the sources pin.
# Built by release/build.sh from lfm.opam and this file only; the sources come in at run time, so a
# code change never rebuilds this image.
FROM ocaml/opam:debian-13-ocaml-5.4

USER root
RUN apt-get update \
 && apt-get install -y --no-install-recommends binutils ca-certificates golang-go rustup \
 && rm -rf /var/lib/apt/lists/* \
 && mkdir -p /work/native/_prebuilt && chown -R opam:opam /work
USER opam

# The pins: native/rust/rust-toolchain.toml and native/go/go.mod. Go fetches its pinned toolchain
# itself; Debian's go would otherwise stay on its own version.
ENV PATH=/home/opam/.cargo/bin:$PATH GOTOOLCHAIN=auto
RUN rustup default 1.95.0 \
 && mkdir -p /tmp/gopin && cd /tmp/gopin \
 && printf 'module pin\n\ngo 1.26\n\ntoolchain go1.26.9\n' > go.mod && go version \
 && rm -rf /tmp/gopin

COPY --chown=opam lfm.opam /tmp/lfm/lfm.opam
RUN opam update -y && opam install -y --deps-only /tmp/lfm

# /work/native/_prebuilt (made above, owned by opam): a named volume mounted there keeps the native
# archives and cargo's build folder between runs, and takes the folder's owner when first created.
WORKDIR /work

# The toolchains for lfm's static Linux binaries (rewrite/design.md, section 10): OCaml with the opam
# dependencies, Rust and Go at the versions the sources pin, on Debian.
#
# Linked fully static against glibc, not musl: a Go c-archive reads argc and argv from the arguments
# libc passes to .init_array functions, which glibc passes and musl does not, so on musl it crashes at
# start-up (golang/go#13492). The static link warns that getpwnam, getaddrinfo and the like would need
# glibc's NSS libraries at run time; lfm calls none of them (Go resolves names itself: netgo and
# osusergo).
#
# Built by release/build.sh from lfm.opam and this file only; the sources come in at run time, so a
# code change never rebuilds this image.
# Pinned by digest: the same base gives the same toolchain on every build.
FROM ocaml/opam:debian-13-ocaml-5.4@sha256:4564ad6a2a5faf1f4d5778e6af1386d901d1ce0a73991f26393d3ec6f92801ba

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

# No opam update: the base image, pinned by digest, carries its own snapshot of opam-repository, so
# the dependencies' versions are as fixed as the image.
COPY --chown=opam lfm.opam /tmp/lfm/lfm.opam
RUN opam install -y --deps-only /tmp/lfm

# /work/native/_prebuilt (made above, owned by opam): a named volume mounted there keeps the native
# archives and cargo's build folder between runs, and takes the folder's owner when first created.
WORKDIR /work

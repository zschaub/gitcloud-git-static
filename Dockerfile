# syntax=docker/dockerfile:1.7
#
# Multi-stage build of a minimal, statically-linked (musl) git binary,
# scoped to exactly what GitCloud needs. See AGENTS.md for the command
# surface and rationale.
#
# Stages: source -> build -> smoketest -> export
#   - source:    download + GPG-verify the upstream release tarball, extract it.
#   - build:     compile a static git against musl with unneeded features
#                (network transports, perl, tcl/tk, gettext, iconv...) compiled out.
#   - smoketest: prove the binary works, in a container with NO system git,
#                by running the exact GitCloud command sequence.
#   - export:    the smoketest-verified binary only, for `--output type=local`.

# Base image pinned by digest so every build (and BUILD.md's provenance line)
# uses exactly the same bytes. smoketest/Dockerfile, the Makefile, and the
# release workflow all read this line - it's the single place to bump it.
ARG ALPINE_IMAGE=alpine:3.23@sha256:469c9ea410b9215eaee7976ba6c0639039b444be8e5d638f7abbada189971eb2
ARG GIT_VERSION=2.56.1

# ---------------------------------------------------------------------------
FROM ${ALPINE_IMAGE} AS source

RUN apk add --no-cache curl gnupg xz tar

COPY keys/junio-hamano.asc /keys/junio-hamano.asc
COPY scripts/verify-source.sh /usr/local/bin/verify-source.sh
RUN chmod +x /usr/local/bin/verify-source.sh

ARG GIT_VERSION
ENV KEY_FILE=/keys/junio-hamano.asc
RUN verify-source.sh "${GIT_VERSION}" /src

# ---------------------------------------------------------------------------
FROM ${ALPINE_IMAGE} AS build

# build-base pulls in gcc/musl-dev/make. zlib-static is required for a true
# static link (zlib-dev alone only ships the shared lib on Alpine).
RUN apk add --no-cache build-base zlib-dev zlib-static linux-headers file

COPY --from=source /src /src
WORKDIR /src

# All build flags live in config.mak (git's own supported config file, which
# its Makefile includes automatically) - see that file for what each flag
# does and why. Keeping them there, not inline here, means package-release.sh
# can embed the exact same file in BUILD.md and the two can never drift.
COPY config.mak /src/config.mak
RUN make -j"$(nproc)" install

# Fail the build outright unless the result is a classic fully-static
# executable: `file` reports a static-PIE as "static-pie linked", not
# "statically linked", so that's rejected here too.
# On musl, `ldd` against a non-dynamic binary refuses to run it ("Not a
# valid dynamic program") rather than printing glibc's "not a dynamic
# executable" message - either phrasing proves there's no dynamic loader
# dependency, which is what we're actually checking for.
RUN file /dist/bin/git && \
    file /dist/bin/git | grep -qi 'statically linked' && \
    { ldd /dist/bin/git 2>&1 | grep -qiE 'not a dynamic|not a valid dynamic'; }

# ---------------------------------------------------------------------------
FROM ${ALPINE_IMAGE} AS smoketest

# No `git` package installed here: any hidden dynamic dependency or PATH
# fallback to a system git would otherwise mask a real gap.
RUN apk add --no-cache file

COPY --from=build /dist/bin/git /git-bin/git
COPY scripts/smoketest.sh /usr/local/bin/smoketest.sh
RUN chmod +x /usr/local/bin/smoketest.sh

RUN smoketest.sh /git-bin/git

# ---------------------------------------------------------------------------
FROM scratch AS export

COPY --from=smoketest /git-bin/git /git

#!/bin/sh
# Bundle a built git binary into a release tarball: the binary itself,
# upstream COPYING (unmodified, from the verified source tree), and a
# generated BUILD.md documenting exactly how it was built.
#
# Usage: package-release.sh <git-version> <arch> <src-dir> <git-binary> <output-dir>
#   git-version  e.g. 2.55.0
#   arch         e.g. amd64 | arm64
#   src-dir      verified upstream source tree (must contain COPYING)
#   git-binary   path to the built, smoketest-passed static git binary
#   output-dir   where to write the tarball + checksum
set -eu

GIT_VERSION="${1:?usage: package-release.sh <git-version> <arch> <src-dir> <git-binary> <output-dir>}"
ARCH="${2:?usage: package-release.sh <git-version> <arch> <src-dir> <git-binary> <output-dir>}"
SRC_DIR="${3:?usage: package-release.sh <git-version> <arch> <src-dir> <git-binary> <output-dir>}"
GIT_BIN="${4:?usage: package-release.sh <git-version> <arch> <src-dir> <git-binary> <output-dir>}"
OUT_DIR="${5:?usage: package-release.sh <git-version> <arch> <src-dir> <git-binary> <output-dir>}"

# Build flags and base image are read from the same files the Dockerfile
# builds from, so BUILD.md always describes the build that actually ran.
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_CONFIG="${REPO_DIR}/config.mak"
BASE_IMAGE="$(sed -n 's/^ARG ALPINE_IMAGE=//p' "${REPO_DIR}/Dockerfile")"

[ -f "${BUILD_CONFIG}" ] || {
    echo "FATAL: ${BUILD_CONFIG} not found" >&2
    exit 1
}
[ -n "${BASE_IMAGE}" ] || {
    echo "FATAL: could not read ARG ALPINE_IMAGE from ${REPO_DIR}/Dockerfile" >&2
    exit 1
}

[ -f "${SRC_DIR}/COPYING" ] || {
    echo "FATAL: ${SRC_DIR}/COPYING not found" >&2
    exit 1
}
[ -x "${GIT_BIN}" ] || {
    echo "FATAL: ${GIT_BIN} not found or not executable" >&2
    exit 1
}

mkdir -p "${OUT_DIR}"
OUT_DIR="$(cd "${OUT_DIR}" && pwd)"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

STAGE="${WORK_DIR}/git-${GIT_VERSION}-linux-${ARCH}"
mkdir -p "$STAGE"

cp "${GIT_BIN}" "${STAGE}/git"
chmod 755 "${STAGE}/git"
cp "${SRC_DIR}/COPYING" "${STAGE}/COPYING"

cat > "${STAGE}/BUILD.md" <<EOF
# git ${GIT_VERSION} - linux/${ARCH} static build

- Upstream version: ${GIT_VERSION}
- Target: linux/${ARCH}, statically linked against musl libc
- Base image: ${BASE_IMAGE}
- Build flags: the \`config.mak\` reproduced below, read by upstream git's
  own Makefile (\`make install\`); no source patches
- Source: verified against the upstream release signature before building
  (see keys/junio-hamano.asc in the gitcloud-git-static repository)
- License: git itself is GPL-2.0-only, unmodified upstream; see COPYING in
  this archive. The build tooling that produced this archive
  (gitcloud-git-static) is licensed separately, under AGPL-3.0-or-later.
- Scope: this binary was smoke-tested against only the commands GitCloud
  runs (commits, rollbacks, diffs, annotated tags, and "download with
  history" through repack), invoked with --exec-path set to the binary's own
  directory, which commands that start a second git process (repack,
  commit's auto-maintenance) require. No network transports, hooks,
  submodules, or LFS were exercised or are guaranteed to work.

## config.mak

\`\`\`make
$(cat "${BUILD_CONFIG}")
\`\`\`
EOF

TARBALL="git-${GIT_VERSION}-linux-${ARCH}.tar.gz"
( cd "$WORK_DIR" && tar -czf "${OUT_DIR}/${TARBALL}" "git-${GIT_VERSION}-linux-${ARCH}" )

( cd "$OUT_DIR" && sha256sum "${TARBALL}" > "${TARBALL}.sha256" )

echo "==> Wrote ${OUT_DIR}/${TARBALL} and ${OUT_DIR}/${TARBALL}.sha256"

#!/bin/sh
# Exercises the git commands GitCloud runs, the way GitCloud runs them,
# against a single binary, inside an environment with no system git.
#
# Usage: smoketest.sh <path-to-git-binary>
#
# Mirrors GitCloud's VcsService (zschaub/gitcloud, lib/Service/VcsService.php):
#   - git is invoked by absolute path, never found on PATH, with
#     `--exec-path=<the binary's own directory>`. Built-ins that start a second
#     git process (repack runs pack-objects, commit runs auto-maintenance) find
#     it through the exec path; the compiled-in one doesn't exist at runtime.
#   - the repository lives *beside* the working tree, so every command gets
#     --git-dir/--work-tree; paths are passed as `:(literal)` pathspecs.
#   - identity comes from `git config`, set before the first commit.
# Covers day-to-day commits/rollbacks, named snapshots (annotated tags), the
# diff views, and "download with history" (a folder's history replayed into a
# new repository with hash-object/update-ref, then `repack`).
#
# stdin is /dev/null and $EDITOR/$VISUAL are unset with GIT_EDITOR=false, so
# `commit -m` and `tag -m` provably never open an editor. Exits nonzero on the
# first failure.
set -eu

GIT_BIN="${1:?usage: smoketest.sh <path-to-git-binary>}"
case "$GIT_BIN" in
    /*) ;;
    *) GIT_BIN="$(pwd)/$GIT_BIN" ;;
esac
EXEC_PATH="$(dirname "$GIT_BIN")"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

unset EDITOR
unset VISUAL
export GIT_EDITOR=false

fail() {
    echo "SMOKETEST FAILED: $*" >&2
    exit 1
}

# git <args...>: run git exactly as GitCloud does (absolute path + exec path).
git_() {
    "$GIT_BIN" "--exec-path=${EXEC_PATH}" "$@" </dev/null
}

# expect <exit-code> <description> <git args...>: run git, require the exit
# code, leave combined output in $OUT.
expect() {
    want="$1"; desc="$2"; shift 2
    set +e
    OUT="$(git_ "$@" 2>&1)"
    rc=$?
    set -e
    [ "$rc" = "$want" ] || fail "${desc}: exit ${rc}, expected ${want}: ${OUT}"
    echo "==> ok: ${desc}"
}

echo "==> Using binary: ${GIT_BIN} (exec path ${EXEC_PATH})"
"$GIT_BIN" --version </dev/null || fail "git --version"

echo "==> No system git may be reachable (it would mask a missing exec path)"
if command -v git >/dev/null 2>&1; then
    fail "a git is on PATH ($(command -v git)); run this where there is none"
fi

echo "==> file/ldd sanity"
file "$GIT_BIN" || true
# glibc's ldd prints "not a dynamic executable"; musl's refuses to run the
# binary at all ("Not a valid dynamic program"). Either phrasing proves
# there's no dynamic loader dependency, which is what we're checking for.
if command -v ldd >/dev/null 2>&1; then
    LDD_OUT="$(ldd "$GIT_BIN" 2>&1 || true)"
    echo "$LDD_OUT"
    echo "$LDD_OUT" | grep -qiE 'not a dynamic|not a valid dynamic' || \
        fail "binary does not appear to be statically linked"
fi

# Layout: the working tree is a user's folder; the repository sits beside it.
WT="${WORK_DIR}/files/Projects"
GD="${WORK_DIR}/files/.gitcloud-Projects"
mkdir -p "${WT}/sub dir"
L=':(literal)'
cd "$WT"

# --- repository setup and identity --------------------------------------
expect 0 "init with --git-dir only" "--git-dir=${GD}" init
LOC_GD="--git-dir=${GD}"
LOC_WT="--work-tree=${WT}"
expect 0 "config core.bare false" "$LOC_GD" "$LOC_WT" config core.bare false
expect 1 "config --get user.email (unset)" "$LOC_GD" "$LOC_WT" config --get user.email
expect 0 "config user.email" "$LOC_GD" "$LOC_WT" config user.email "smoketest@gitcloud.invalid"
expect 0 "config user.name" "$LOC_GD" "$LOC_WT" config user.name "GitCloud Smoketest"
expect 0 "config --get user.name" "$LOC_GD" "$LOC_WT" config --get user.name
[ "$OUT" = "GitCloud Smoketest" ] || fail "config --get user.name returned: ${OUT}"

# --- commit, with names that must be matched literally -------------------
printf 'hello from gitcloud\n' > "${WT}/file.txt"
printf 'star\n' > "${WT}/report-*.txt"
printf 'other\n' > "${WT}/report-1.txt"
printf 'unicode\n' > "${WT}/sub dir/naïve café.md"
expect 0 "add -- :(literal) paths" "$LOC_GD" "$LOC_WT" add -- \
    "${L}file.txt" "${L}report-*.txt" "${L}sub dir/naïve café.md"
expect 0 "ls-files -z -- :(literal) glob characters" "$LOC_GD" "$LOC_WT" ls-files -z -- "${L}report-1.txt"
[ -z "$OUT" ] || fail "literal pathspec 'report-*.txt' also matched report-1.txt"
expect 1 "diff --cached --quiet (staged changes)" "$LOC_GD" "$LOC_WT" diff --cached --quiet
expect 0 "commit -m (never opens \$EDITOR)" "$LOC_GD" "$LOC_WT" commit -m "initial commit"
expect 0 "rev-parse HEAD" "$LOC_GD" "$LOC_WT" rev-parse HEAD
FIRST_HASH="$OUT"
expr "$FIRST_HASH" : '[0-9a-f]\{40\}$' >/dev/null || fail "rev-parse HEAD returned: ${FIRST_HASH}"

# --- status and diff of a modified file -----------------------------------
printf 'modified\n' > "${WT}/file.txt"
expect 0 "status --porcelain -z" "$LOC_GD" "$LOC_WT" status --porcelain -z -- "${L}file.txt"
case "$OUT" in
    " M file.txt"*) : ;;
    *) fail "unexpected status --porcelain -z output: ${OUT}" ;;
esac
expect 0 "diff --numstat -z --no-renames HEAD" "$LOC_GD" "$LOC_WT" diff --numstat -z --no-renames --no-ext-diff --no-textconv HEAD --
expect 0 "diff HEAD -- path" "$LOC_GD" "$LOC_WT" diff --no-color --no-ext-diff --no-textconv HEAD -- "${L}file.txt"
echo "$OUT" | grep -q '^+modified' || fail "diff did not show the change: ${OUT}"
expect 0 "add modified file" "$LOC_GD" "$LOC_WT" add -- "${L}file.txt"
expect 0 "commit second revision" "$LOC_GD" "$LOC_WT" commit -q -m "second commit"
expect 0 "rev-parse HEAD (second)" "$LOC_GD" "$LOC_WT" rev-parse HEAD
SECOND_HASH="$OUT"

# --- rollback ---------------------------------------------------------------
expect 0 "checkout <hash> -- <path> (rollback)" "$LOC_GD" "$LOC_WT" checkout "$FIRST_HASH" -- "${L}file.txt"
CONTENT="$(cat "${WT}/file.txt")"
[ "$CONTENT" = "hello from gitcloud" ] || fail "checkout did not restore original content, got: ${CONTENT}"
expect 0 "diff --cached --name-only -z" "$LOC_GD" "$LOC_WT" diff --cached --name-only -z
expect 0 "commit the rollback" "$LOC_GD" "$LOC_WT" commit -q -m "roll back file.txt"
expect 0 "diff -R <hash> -- path" "$LOC_GD" "$LOC_WT" diff --no-color --no-ext-diff --no-textconv -R "$SECOND_HASH" -- "${L}file.txt"
expect 0 "rev-parse --verify --quiet <commit>:<path>" "$LOC_GD" "$LOC_WT" rev-parse --verify --quiet "${FIRST_HASH}:sub dir/naïve café.md"
expect 0 "hash-object -t tree /dev/null (empty tree)" "$LOC_GD" "$LOC_WT" hash-object -t tree /dev/null
EMPTY_TREE="$OUT"
expect 0 "diff --numstat <empty tree> <commit>" "$LOC_GD" "$LOC_WT" diff --numstat --no-ext-diff --no-textconv "$EMPTY_TREE" "$FIRST_HASH" -- "${L}file.txt"
expect 0 "rev-parse <commit>:<path> (blob)" "$LOC_GD" "$LOC_WT" rev-parse "${FIRST_HASH}:file.txt"
FIRST_BLOB="$OUT"
expect 0 "rev-parse <commit>:<path> (blob, second)" "$LOC_GD" "$LOC_WT" rev-parse "${SECOND_HASH}:file.txt"
expect 0 "diff <blob> <blob>" "$LOC_GD" "$LOC_WT" diff --no-color --no-ext-diff --no-textconv "$FIRST_BLOB" "$OUT"
echo "$OUT" | grep -q '^+modified' || fail "blob diff did not show the change: ${OUT}"
expect 0 "log" "$LOC_GD" "$LOC_WT" log
echo "$OUT" | grep -q "initial commit" || fail "log did not contain the first commit"

# --- named snapshots (annotated tags) --------------------------------------
expect 0 "check-ref-format refs/tags/<slug>" "$LOC_GD" "$LOC_WT" check-ref-format refs/tags/v1-final
expect 1 "rev-parse --verify --quiet <missing tag>" "$LOC_GD" "$LOC_WT" rev-parse --verify --quiet refs/tags/v1-final
expect 0 "tag -a -f -m (never opens \$EDITOR)" "$LOC_GD" "$LOC_WT" tag -a -f -m "v1 final" v1-final "$FIRST_HASH"
expect 0 "cat-file tag" "$LOC_GD" "$LOC_WT" cat-file tag refs/tags/v1-final
expect 0 "tag -a (scratch tag)" "$LOC_GD" "$LOC_WT" tag -a -m scratch scratch "$FIRST_HASH"
expect 0 "tag -d" "$LOC_GD" "$LOC_WT" tag -d scratch

# --- download with history: replay "sub dir" into a new repository ---------
EXPORT_WORK="${WORK_DIR}/export"
EXPORT_REPO="${EXPORT_WORK}/repo"
EGD="${EXPORT_REPO}/.git"
mkdir -p "$EXPORT_REPO"
expect 0 "export: init -q <repo>" init -q "$EXPORT_REPO"
mkdir -p "${EGD}/objects/info"
echo "${GD}/objects" > "${EGD}/objects/info/alternates"
expect 0 "export: rev-list --reverse HEAD -- <folder>" "$LOC_GD" "$LOC_WT" rev-list --reverse HEAD -- "${L}sub dir"
PARENT=""
for COMMIT in $OUT; do
    expect 0 "export: rev-parse <commit>:<folder>/" "$LOC_GD" "$LOC_WT" rev-parse --verify --quiet "${COMMIT}:sub dir/"
    TREE="$OUT"
    expect 0 "export: cat-file commit" "$LOC_GD" "$LOC_WT" cat-file commit "$COMMIT"
    {
        echo "tree ${TREE}"
        [ -z "$PARENT" ] || echo "parent ${PARENT}"
        printf '%s\n' "$OUT" | sed -e '1d' -e '/^parent /d'
    } > "${EXPORT_WORK}/commit"
    expect 0 "export: hash-object -t commit -w" "--git-dir=${EGD}" hash-object -t commit -w "${EXPORT_WORK}/commit"
    PARENT="$OUT"
done
expect 0 "export: ls-tree -r -l -z (folder size)" "--git-dir=${EGD}" ls-tree -r -l -z "$TREE"
expect 0 "export: cat-file tag" "$LOC_GD" "$LOC_WT" cat-file tag refs/tags/v1-final
printf '%s\n' "$OUT" | sed "1s/^object .*/object ${PARENT}/" > "${EXPORT_WORK}/tag"
expect 0 "export: hash-object -t tag -w" "--git-dir=${EGD}" hash-object -t tag -w "${EXPORT_WORK}/tag"
NEW_TAG="$OUT"
expect 0 "export: update-ref tag" "--git-dir=${EGD}" -c core.logAllRefUpdates=false update-ref refs/tags/v1-final "$NEW_TAG"
expect 0 "export: update-ref branch" "--git-dir=${EGD}" -c core.logAllRefUpdates=false update-ref refs/heads/main "$PARENT"
expect 0 "export: symbolic-ref HEAD" "--git-dir=${EGD}" -c core.logAllRefUpdates=false symbolic-ref HEAD refs/heads/main
# repack runs pack-objects as a second git process: this is the step that
# proves the exec path works with no git on PATH.
expect 0 "export: repack -a -d -n -q (runs pack-objects)" "--git-dir=${EGD}" repack -a -d -n -q
rm -f "${EGD}/objects/info/alternates"
cd "$EXPORT_REPO"
expect 0 "export: config core.symlinks false" "--git-dir=${EGD}" "--work-tree=${EXPORT_REPO}" config core.symlinks false
expect 0 "export: read-tree -u --reset HEAD (without alternates)" "--git-dir=${EGD}" "--work-tree=${EXPORT_REPO}" read-tree -u --reset HEAD
[ -f "${EXPORT_REPO}/naïve café.md" ] || fail "export: folder content was not checked out at the repository root"
expect 0 "export: fsck --full --strict (self-contained)" "--git-dir=${EGD}" fsck --full --strict --no-progress

echo "==> SMOKETEST PASSED"

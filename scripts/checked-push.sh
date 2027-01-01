#!/bin/sh
# Check the commit, not the caller's index or working files.
set -eu

die() { echo "$*" >&2; exit 1; }
quiet_git() {
  GIT_GRAFT_FILE=/dev/null GIT_NO_LAZY_FETCH=1 GIT_TRACE=0 GIT_TRACE_PACKET=0 GIT_TRACE_CURL=0 \
    GIT_TRACE2=0 GIT_TRACE2_EVENT=0 GIT_TRACE2_PERF=0 \
    git --no-replace-objects "$@" 2>/dev/null
}
[ "$#" -eq 0 ] || die 'usage: scripts/checked-push.sh'
root=$(quiet_git rev-parse --show-toplevel) || die 'Run from the repository root.'
[ "$(pwd -P)" = "$root" ] || die 'Run from the repository root.'
ref=$(quiet_git symbolic-ref --quiet HEAD) || die 'Check out a branch first.'
case "$ref" in
  refs/heads/main) die 'Do not push main.' ;;
  refs/heads/*) ;;
  *) die 'Expected a local branch.' ;;
esac
sha=$(quiet_git rev-parse --verify 'HEAD^{commit}') || die 'Could not resolve HEAD.'

canonical=https://github.com/i-Hun/kumonren
newline='
'
public_git() {
  # Git resolves fetch and push rewrites separately. Preserve all output lines.
  fetch_urls=$(quiet_git remote get-url --all origin && printf .) ||
    die 'Could not resolve the origin fetch URL.'
  push_urls=$(quiet_git remote get-url --push --all origin && printf .) ||
    die 'Could not resolve the origin push URL.'
  for urls in "$fetch_urls" "$push_urls"; do
    case "$urls" in
      "$canonical$newline."|"$canonical.git$newline.") ;;
      *) die 'origin must have one approved public HTTPS URL for fetch and one for push.' ;;
    esac
  done
  # Refuse to follow a renamed or transferred repository to another destination.
  GIT_ALLOW_PROTOCOL=https quiet_git \
    -c "http.$canonical.followRedirects=false" \
    -c "http.$canonical.git.followRedirects=false" "$@"
}

public_git fetch --no-tags --no-prune --no-recurse-submodules --refmap= \
  origin refs/heads/main:refs/remotes/origin/main >/dev/null ||
  die 'Could not fetch public origin/main.'
base=$(quiet_git rev-parse --verify 'refs/remotes/origin/main^{commit}') ||
  die 'Could not resolve public origin/main.'
# Preserve extra lines so duplicate or multiline pin values are rejected.
public_root=$(quiet_git config --local --get-all kumonren.publicRoot && printf .) ||
  die 'Set local kumonren.publicRoot to the independently verified public root.'
public_root=${public_root%"$newline."}
case "$public_root" in
  *[!0123456789abcdef]*) die 'Invalid local kumonren.publicRoot.' ;;
esac
[ "${#public_root}" -eq 40 ] || die 'Invalid local kumonren.publicRoot.'
roots=$(quiet_git rev-list --max-parents=0 "$base") ||
  die 'Could not verify the public origin/main root.'
[ "$roots" = "$public_root" ] || die 'Public origin/main does not have the pinned single root.'
quiet_git merge-base --is-ancestor "$base" "$sha" ||
  die 'Bring the branch up to date with origin/main first.'
set -- --base "$base" --head "$sha"

# An absent destination is a new branch, not a reason to skip the public base.
status=0
advertisement=$(public_git ls-remote --exit-code --refs origin "$ref") || status=$?
case "$status" in
  0)
    tab=$(printf '\t')
    case "$advertisement" in
      *"$tab$ref") destination=${advertisement%"$tab$ref"} ;;
      *) die 'Could not parse the destination branch tip.' ;;
    esac
    case "$destination" in
      ''|*[!0-9a-f]*) die 'Could not parse the destination branch tip.' ;;
    esac
    if ! quiet_git cat-file -e "$destination^{commit}"; then
      public_git fetch --no-tags --no-write-fetch-head --no-recurse-submodules --refmap= \
        origin "$destination" >/dev/null || die 'Could not fetch the destination branch tip.'
    fi
    set -- "$@" --destination "$destination"
    ;;
  2) ;;
  *) die 'Could not verify the destination branch.' ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/checked-push.XXXXXXXX")
tree=$tmp/tree
scanner=$tmp/check_public_history.py
cleanup() {
  if [ -d "$tree" ]; then
    quiet_git worktree remove --force "$tree" >/dev/null || return 1
  fi
  rm -f "$scanner"
  rmdir "$tmp"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
# Run the checker from the approved base, not a possibly modified outgoing copy.
quiet_git cat-file blob "$base:scripts/check_public_history.py" >"$scanner" ||
  die 'The public base does not contain the approved history checker.'
python3 "$scanner" "$@"
quiet_git worktree add --quiet --detach "$tree" "$sha" >/dev/null ||
  die 'Could not check out the commit for verification.'
(
  cd "$tree"
  changes=$(quiet_git status --porcelain --untracked-files=all) ||
    die 'Could not verify the check worktree.'
  [ -z "$changes" ] || die 'The check worktree is not clean.'
  python3 scripts/test_check_code.py &&
    python3 scripts/test_ci_select.py &&
    python3 scripts/test_tool_versions.py &&
    python3 scripts/test_check_public_history.py &&
    python3 -B scripts/test_cli_bundle.py &&
    python3 -B scripts/test_compose_secrets.py &&
    python3 -B scripts/test_release_artifacts.py &&
    python3 scripts/check_code.py &&
    python3 scripts/link_check.py
)
cleanup
trap - EXIT HUP INT TERM
public_git -c remote.origin.mirror=false push --no-follow-tags --recurse-submodules=no \
  origin "$sha:$ref" >/dev/null || die 'Could not push the checked commit.'

#!/usr/bin/env bash
# Raises one library's version on the branch to release from, commits and pushes:
#     .github/release/raise_version.sh <library> <new version> reuse|build|none
# reuse takes the archives of the version before, build makes new ones, none is for a library without an archive. It publishes nothing: it prints the commands that try and
# publish it. The workflow reads the branch on GitHub, so the push comes first. Not on trunk, and one library at a time: while another one's version isn't published, it refuses.
# What it changes: see raise_version.py. It pulls, and pushes the whole branch, so use a clone with nothing else on that branch.
set -euo pipefail
die() { echo "raise_version: $1"; exit 1; }
[ $# = 3 ] || die "usage: raise_version.sh <library> <new version> reuse|build|none"
lib=$1 new=$2 how=$3
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
cd "$(git rev-parse --show-toplevel)"
branch=$(git symbolic-ref --short HEAD) || die "not on a branch"
[ "$branch" != trunk ] || die "this is trunk: release from a branch"
[ -z "$(git status --porcelain --untracked-files=no)" ] || die "there are changes that aren't committed"
repository=PowerUser64/jai-libs
remote=https://github.com/$repository.git
GIT=(git -c credential.helper= -c 'credential.helper=!gh auth git-credential')
"${GIT[@]}" pull -q --ff-only "$remote" "$branch"
[ "$(git rev-parse HEAD)" = "$(git ls-remote "$remote" "refs/heads/$branch" | cut -f1)" ] || die "there are commits here that aren't on GitHub, and they'd be pushed too"
# A release's checksums name its version, and are committed once it's out. A library that has none yet is new.
for sums in */*/tools/prebuilts.sha256; do
  folder=${sums%/tools/prebuilts.sha256} name=$(basename "${sums%/tools/prebuilts.sha256}")
  version=$(sed -n 's/^version *= *"\(.*\)"/\1/p' "$folder/jai-libs.toml")
  grep -qF "  $name-$version.json" "$sums" || die "$name $version isn't published, or its checksums aren't committed. Finish or undo that one first"
done
out=$(python3 -I "$here/raise_version.py" . "$lib" "$new" "$how") || { echo "$out"; exit 1; }
echo "$out"
old=$(sed -n 's/^old //p' <<< "$out")
git add -u
git diff --cached --stat
echo "Other places in its README that name $old. A \"Changed after\" note is right as it is:"
grep -nF -- "$old" */"$lib"/README.md | cut -c1-160 || true
git commit -q -m "$lib $new: the version for a new package"
"${GIT[@]}" push -q "$remote" "HEAD:refs/heads/$branch"
if grep -qx facts <<< "$out"; then
  echo "The status page has to be written again, before the release: jaic tools/official_status/status.jai - -write, with every library's archive here. Commit and push it."
fi
reuse=""
[ "$how" != reuse ] || reuse=" -f reuse=$old"
run="gh workflow run publish-prebuilts.yml -R $repository --ref $branch -f lib=$lib -f version=$new$reuse"
echo "Pushed to $branch."
if [ "$how" = none ]; then
  echo "It has no archive, so there's nothing to build and try. This PUBLISHES it:"
else
  echo "A trial, which publishes nothing:"
  echo "  $run -f mode=build -f platforms=no-macos"
  echo "When it's green, and $branch is still at the commit it ran on, this PUBLISHES it:"
fi
echo "  $run -f mode=release"

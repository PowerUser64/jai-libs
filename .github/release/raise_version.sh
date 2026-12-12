#!/usr/bin/env bash
# Raises one library's version on the branch to release from, commits and pushes:
#     .github/release/raise_version.sh <library> <new version> reuse|build|none
# reuse takes the archives of the version before, build makes new ones, none is for a library without an archive. It publishes nothing: it prints the commands that try and
# publish it. The workflow reads the branch on GitHub, so the push comes first. Not on trunk, and one library at a time: while another one's version isn't published, it refuses.
# What it changes and refuses: see raise_version.py. It pulls, so use a clone with nothing else on that branch.
# The commit is made in a temporary worktree and gets to this clone only once GitHub has it. So whatever stops this, run the same command again: it either starts anew, or finds
# the version raised and prints the commands again.
set -euo pipefail
die() { echo "raise_version: $1"; exit 1; }
[ $# = 3 ] || die "usage: raise_version.sh <library> <new version> reuse|build|none"
lib=$1 new=$2 how=$3
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
cd "$(git rev-parse --show-toplevel)"
branch=$(git symbolic-ref --short HEAD) || die "not on a branch"
[ "$branch" != trunk ] || die "this is trunk: release from a branch"
[[ "$branch" =~ ^[A-Za-z0-9][A-Za-z0-9._/-]*$ ]] || die "the branch's name has characters that don't fit in a command"
[ -z "$(git status --porcelain --untracked-files=no)" ] || die "there are changes that aren't committed"
repository=PowerUser64/jai-libs
remote=https://github.com/$repository.git
GIT=(git -c credential.helper= -c 'credential.helper=!gh auth git-credential')
"${GIT[@]}" pull -q --ff-only "$remote" "$branch" || die "can't pull $branch from GitHub"
head=$(git rev-parse HEAD)
[ "$head" = "$("${GIT[@]}" ls-remote "$remote" "refs/heads/$branch" | cut -f1)" ] || die "there are commits here that aren't on GitHub, and they'd be pushed too"
# The printed commands use these inputs. Without `mode` the workflow would publish at once.
workflow=.github/workflows/publish-prebuilts.yml
for input in mode reuse platforms; do
  grep -qE "^ {6}$input:" "$workflow" || die "$branch's $workflow has no input \"$input\": merge the branch that adds it first"
done

temporary=$(mktemp -d)
trap 'git worktree remove --force "$temporary/tree" 2>/dev/null || true; rm -rf "$temporary"' EXIT
"${GIT[@]}" ls-remote --tags "$remote" > "$temporary/ls" || die "can't read GitHub's tags"
sed -n 's|^[0-9a-f]*\trefs/tags/\([^^]*\)$|\1|p' "$temporary/ls" > "$temporary/tags"

# Raised by an earlier run, or by hand? Then start from the commit before, to see that this would do the same, and which version the archives come from.
manifest=""
for file in bindings/"$lib"/jai-libs.toml libs/"$lib"/jai-libs.toml ports/"$lib"/jai-libs.toml; do [ ! -f "$file" ] || manifest=$file; done
from=$head raised=""
if [ -n "$manifest" ] && [ "$(sed -n 's/^version *= *"\(.*\)"/\1/p' "$manifest")" = "$new" ]; then
  ! grep -qxF -- "$lib-$new" "$temporary/tags" || die "$lib $new is out already"
  raised=$(git log -1 --format=%H -S"version = \"$new\"" -- "$manifest")
  from=$(git rev-parse -q --verify "$raised^") && git cat-file -e "$from:$manifest" 2>/dev/null || die "$lib is at $new already, and it's its first version: nothing to raise"
fi
git worktree add -q --detach "$temporary/tree" "$from"
out=$(python3 -I "$here/raise_version.py" "$temporary/tree" "$lib" "$new" "$how" "$temporary/tags") || { echo "$out"; exit 1; }
old=$(sed -n 's/^old //p' <<< "$out")
if [ -n "$raised" ]; then
  said=$(git log -1 --format=%s "$raised" | sed -n 's/^.*: the version for a new package (\(.*\))$/\1/p')
  [ -z "$said" ] || [ "$said" = "$how" ] || die "$lib was raised to $new with \"$said\", in ${raised:0:10}, and not with \"$how\""
  while read -r file; do   # the status page's words are a person's when somebody has raised it by hand
    [ "$file" = tools/official_status/facts.txt ] || git show "$raised:$file" | cmp -s - "$temporary/tree/$file" || die "$lib is at $new already, but ${raised:0:10} has another $file than \"$how\" makes. Look at that commit"
  done < <(sed -n 's/^changed //p' <<< "$out")
  # That was the commit that raised it. What's published is the branch as it is now.
  git -C "$temporary/tree" reset -q --hard
  git -C "$temporary/tree" checkout -q --detach "$head"
  python3 -I "$here/raise_version.py" raised "$temporary/tree" "$lib" "$old" "$new" "$how" "$temporary/tags" 2>&1 || die "$lib was raised to $new in ${raised:0:10}, and what came after doesn't fit. Don't publish it like this"
  echo "$lib was raised from $old to $new in ${raised:0:10}, and isn't published yet."
else
  echo "$out"
  git -C "$temporary/tree" add -u
  git -C "$temporary/tree" diff --cached --stat
  echo "Other places in its README that name $old. A \"Changed after\" note is right as it is:"
  grep -nF -- "$old" "$temporary/tree/$(dirname "$manifest")/README.md" | cut -c1-160 || true
  git -C "$temporary/tree" commit -q -m "$lib $new: the version for a new package ($how)"
  commit=$(git -C "$temporary/tree" rev-parse HEAD)
  "${GIT[@]}" push -q "$remote" "$commit:refs/heads/$branch" || die "the push failed, and nothing has changed here. Run the same command again"
  git merge -q --ff-only "$commit"
  echo "Pushed to $branch."
fi
if grep -qx facts <<< "$out"; then
  echo "The status page has to be written again, before the release: jaic tools/official_status/status.jai - -write, with every library's archive here. Commit and push it."
fi
reuse=""
[ "$how" != reuse ] || reuse=" -f reuse=$old"
run="gh workflow run publish-prebuilts.yml -R $repository --ref $branch -f lib=$lib -f version=$new$reuse"
if [ "$how" = none ]; then
  echo "It has no archive, so there's nothing to build and try. This PUBLISHES it:"
else
  echo "A trial, which publishes nothing:"
  echo "  $run -f mode=build -f platforms=no-macos"
  if [ "$how" = build ] && grep -q "^$lib	" "$here/raised_facts.txt"; then
    echo "Once it's out, look at the published archive: $lib's line in tools/official_status/facts.txt says what isn't known of it. Then delete its row in .github/release/raised_facts.txt."
  fi
  echo "When the trial is green, and $branch is still at the commit it ran on, this PUBLISHES it:"
fi
echo "  $run -f mode=release"

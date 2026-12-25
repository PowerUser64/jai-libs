#!/usr/bin/env bash
# Lists the repository's Actions artifacts, and deletes those that match only when --yes is given. It deletes artifacts and
# nothing else: no runs, logs, caches or releases. Run it by hand, with gh logged in as someone who can write to the repository.
#
#   .github/artifacts/delete_old.sh [-R owner/repo] [--older-than DAYS] [--name REGEX] [--branch NAME] [--yes]
#
#   -R             the repository; GH_REPO, or PowerUser64/jai-libs
#   --older-than   only artifacts made more than DAYS days ago (default 2, so that the jobs that are running keep theirs). 0 takes all
#   --name         only artifacts whose name matches this extended regular expression, such as '^plugins-' or '^packed-'
#   --branch       only artifacts of runs on this branch
#   --yes          delete them. Without it nothing is deleted: it only lists what would be, and the space that it would free
#
# Artifacts that have expired are already gone from the storage: they're counted apart, and never deleted.
# Test: .github/artifacts/delete_old_test.sh, against a model of gh.
set -euo pipefail

repo="${GH_REPO:-PowerUser64/jai-libs}"
days=2
name_re=""
branch=""
yes=false
usage() { sed -n '5,12p' "$0" | sed 's/^# \{0,1\}//'; }
value() { if [ $# -lt 2 ] || [ -z "$2" ]; then echo "$1 needs a value" >&2; exit 2; fi; }
while [ $# -gt 0 ]; do
  case "$1" in
    -R|--repo) value "$@"; repo="$2"; shift 2 ;;
    --older-than) value "$@"; days="$2"; shift 2 ;;
    --name) value "$@"; name_re="$2"; shift 2 ;;
    --branch) value "$@"; branch="$2"; shift 2 ;;
    --yes) yes=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done
[[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || { echo "Not owner/repo: $repo" >&2; exit 2; }
[[ "$days" =~ ^[0-9]+$ ]] || { echo "--older-than takes a whole number of days: $days" >&2; exit 2; }
if [ -n "$name_re" ]; then
  # A regex that grep can't read would match nothing, and look like "nothing to delete".
  rc=0; echo | grep -qE -- "$name_re" || rc=$?
  [ "$rc" -le 1 ] || { echo "Not a regular expression that grep -E reads: $name_re" >&2; exit 2; }
fi

# ISO 8601 times in UTC compare as text. GNU date, or BSD date on macOS.
cutoff=$(date -u -d "-$days days" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -v-"$days"d +%Y-%m-%dT%H:%M:%SZ)

# The whole list first, then the deletions, so that deleting doesn't move the pages under the listing.
list=$(mktemp)
picked=$(mktemp)
trap 'rm -f "$list" "$picked"' EXIT
gh api --paginate "repos/$repo/actions/artifacts?per_page=100" \
  --jq '.artifacts[] | [.id, .name, .size_in_bytes, .created_at, .expired, (.workflow_run.id // 0), (.workflow_run.head_branch // "-")] | @tsv' > "$list"

total=$(wc -l < "$list" | tr -d ' ')
n=0
bytes=0
expired_n=0
printf '%-12s %10s  %-20s %-12s %-28s %s\n' id MB created run branch name
while IFS=$'\t' read -r id name size created expired run head; do
  [ -n "$id" ] || continue
  [[ "$id" =~ ^[0-9]+$ && "$size" =~ ^[0-9]+$ ]] || { echo "Unexpected line from the API: $id $name" >&2; exit 1; }
  [[ "$created" < "$cutoff" ]] || continue
  if [ -n "$name_re" ] && ! grep -qE -- "$name_re" <<< "$name"; then continue; fi
  if [ -n "$branch" ] && [ "$head" != "$branch" ]; then continue; fi
  if [ "$expired" = true ]; then expired_n=$((expired_n + 1)); continue; fi
  n=$((n + 1))
  printf '%s\t%s\t%s\n' "$id" "$size" "$name" >> "$picked"
  bytes=$((bytes + size))
  printf '%-12s %10s  %-20s %-12s %-28s %s\n' "$id" "$(awk -v b="$size" 'BEGIN { printf "%.1f", b / 1e6 }')" "${created%Z}" "$run" "$head" "$name"
done < "$list"

mb() { awk -v b="$1" 'BEGIN { printf "%.1f MB", b / 1e6 }'; }
echo
echo "$repo: $total artifacts listed, $n match (made before $cutoff), $(mb "$bytes") in all. $expired_n more match but have expired already."
if [ "$yes" != true ]; then
  echo "Nothing deleted: that was a dry run. Add --yes to delete these $n."
  exit 0
fi

freed=0
failed=0
i=0
while IFS=$'\t' read -r id size name; do
  i=$((i + 1))
  if gh api -X DELETE "repos/$repo/actions/artifacts/$id" > /dev/null; then
    freed=$((freed + size))
    echo "[$i/$n] deleted $id $name"
  else
    failed=$((failed + 1))
    echo "[$i/$n] FAILED to delete $id $name" >&2
  fi
done < "$picked"
echo "Deleted $((n - failed)) artifacts: $(mb "$freed") freed. GitHub's storage figure follows within a few hours."
[ "$failed" = 0 ] || { echo "$failed deletions failed." >&2; exit 1; }

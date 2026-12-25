#!/usr/bin/env bash
# Tests delete_old.sh against a model of gh put first on PATH: it never reaches GitHub. The model keeps its artifacts in a JSON
# file, serves them in pages as the API does (newest first), applies --jq with jq to each page as gh does, deletes on
# `api -X DELETE repos/<repo>/actions/artifacts/<id>`, and refuses every other call.
#   .github/artifacts/delete_old_test.sh [script to test, by default delete_old.sh beside this]
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
script="${1:-$here/delete_old.sh}"
command -v jq > /dev/null || { echo "needs jq"; exit 2; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/bin"

cat > "$work/bin/gh" << 'EOF'
#!/usr/bin/env python3
import json, os, re, subprocess, sys
state, log = os.environ["FAKE_GH_STATE"], os.environ["FAKE_GH_LOG"]
args = sys.argv[1:]
with open(log, "a") as f: f.write(" ".join(args) + "\n")
def refuse(why): sys.stderr.write(f"fake gh: {why}: {args}\n"); sys.exit(99)
arts = json.load(open(state))
if args[:1] != ["api"]: refuse("not an api call")
if args[1:3] == ["-X", "DELETE"] and len(args) == 4:
    m = re.fullmatch(r"repos/([^/]+/[^/]+)/actions/artifacts/(\d+)", args[3])
    if not m or m.group(1) != os.environ["FAKE_GH_REPO"]: refuse("DELETE of something else")
    aid = int(m.group(2))
    if str(aid) in os.environ.get("FAKE_GH_FAIL", "").split(","): sys.stderr.write("HTTP 500\n"); sys.exit(1)
    if not any(a["id"] == aid for a in arts): sys.stderr.write("HTTP 404\n"); sys.exit(1)
    json.dump([a for a in arts if a["id"] != aid], open(state, "w"))
    sys.exit(0)
if len(args) == 5 and args[1] == "--paginate" and args[3] == "--jq":
    m = re.fullmatch(r"repos/([^/]+/[^/]+)/actions/artifacts\?per_page=(\d+)", args[2])
    if not m or m.group(1) != os.environ["FAKE_GH_REPO"]: refuse("listing of something else")
    per = min(int(m.group(2)), int(os.environ.get("FAKE_GH_PAGE", "100")))
    arts.sort(key=lambda a: a["created_at"], reverse=True)
    for i in range(0, max(len(arts), 1), per):
        page = {"total_count": len(arts), "artifacts": arts[i:i + per]}
        sys.stdout.write(subprocess.run(["jq", "-r", args[4]], input=json.dumps(page), capture_output=True, text=True, check=True).stdout)
    sys.exit(0)
refuse("unexpected call")
EOF
chmod +x "$work/bin/gh"

export PATH="$work/bin:$PATH" FAKE_GH_STATE="$work/state.json" FAKE_GH_LOG="$work/log" FAKE_GH_REPO=PowerUser64/jai-libs
unset GH_REPO FAKE_GH_FAIL FAKE_GH_PAGE
ago() { date -u -d "-$1 hours" +%Y-%m-%dT%H:%M:%SZ; }

# id name MB hours-ago expired branch
fixture() {
  python3 -I -c '
import json, sys
rows = [l.split() for l in sys.stdin if l.strip()]
print(json.dumps([{"id": int(r[0]), "name": r[1], "size_in_bytes": int(float(r[2]) * 1e6), "created_at": r[3], "expired": r[4] == "true",
                   "workflow_run": {"id": 9000 + int(r[0]), "head_branch": r[5]}} for r in rows]))' > "$FAKE_GH_STATE"
  : > "$FAKE_GH_LOG"
}
standard() {
  fixture << EOF
1 plugins-linux-x64 120 $(ago 400) false trunk
2 plugins-faust-jit-windows-x64 300 $(ago 100) false ci/demo
3 packed-faust 350 $(ago 90) false ci/release-faust
4 faust-linux-x64 80 $(ago 90) false ci/release-faust
5 index 0.5 $(ago 20) false trunk
6 plugins-denoise-linux-x64 50 $(ago 1) false trunk
7 packed-zstd 2 $(ago 500) true ci/release-zstd
EOF
}

fails=0; n=0
check() {  # description, then a command that must succeed
  n=$((n + 1)); local what="$1"; shift
  if "$@"; then echo "ok   $what"; else echo "FAIL $what"; fails=$((fails + 1)); fi
}
left() { python3 -I -c 'import json,sys; print(" ".join(str(a["id"]) for a in sorted(json.load(open(sys.argv[1])), key=lambda a: a["id"])))' "$FAKE_GH_STATE"; }
lacks() { ! grep -qE -- "$1(\$|[^0-9])" <<< "$2"; }
deletes() { grep -c -- '-X DELETE' "$FAKE_GH_LOG" || true; }

# 1. The default is a dry run: everything older than 2 days listed, nothing deleted.
standard; out=$(bash "$script" 2>&1); rc=$?
check "dry run ends 0" [ "$rc" = 0 ]
check "dry run deletes nothing" [ "$(deletes)" = 0 ]
check "dry run leaves every artifact" [ "$(left)" = "1 2 3 4 5 6 7" ]
check "dry run counts 4 (not the new ones, not the expired one)" grep -q "4 match" <<< "$out"
check "dry run adds up their size" grep -q "850.0 MB in all" <<< "$out"
check "dry run says the expired one apart" grep -q "1 more match but have expired" <<< "$out"
check "dry run says it deleted nothing" grep -q "Nothing deleted" <<< "$out"
check "dry run lists what it would delete" grep -q "packed-faust" <<< "$out"
check "dry run doesn't list what's too new" lacks "plugins-denoise" "$out"

# 2. --yes deletes exactly those, and says how much that freed.
standard; out=$(bash "$script" --yes 2>&1); rc=$?
check "--yes ends 0" [ "$rc" = 0 ]
check "--yes deletes the 4 old ones only" [ "$(left)" = "5 6 7" ]
check "--yes prints the space freed" grep -q "Deleted 4 artifacts: 850.0 MB freed" <<< "$out"
check "--yes never deletes an expired one" lacks "artifacts/7" "$(cat "$FAKE_GH_LOG")"

# 3. Filters: age, name, branch, repository.
standard; bash "$script" --yes --older-than 10 > /dev/null 2>&1
check "--older-than 10 takes only what's older than 240 hours" [ "$(left)" = "2 3 4 5 6 7" ]
standard; bash "$script" --yes --older-than 0 > /dev/null 2>&1
check "--older-than 0 takes all but the expired" [ "$(left)" = "7" ]
standard; bash "$script" --yes --name '^plugins-' --older-than 0 > /dev/null 2>&1
check "--name '^plugins-' takes only plugins" [ "$(left)" = "3 4 5 7" ]
standard; bash "$script" --yes --branch ci/release-faust > /dev/null 2>&1
check "--branch takes only that branch's" [ "$(left)" = "1 2 5 6 7" ]
standard; FAKE_GH_REPO=someone/else bash "$script" -R someone/else > /dev/null 2>&1
check "-R names the repository in the calls" grep -q "repos/someone/else/actions/artifacts" "$FAKE_GH_LOG"
standard; GH_REPO=other/repo FAKE_GH_REPO=other/repo bash "$script" > /dev/null 2>&1
check "GH_REPO names the repository" grep -q "repos/other/repo/actions/artifacts" "$FAKE_GH_LOG"

# 4. Pagination: 250 artifacts in pages of 100.
python3 -I -c '
import json, sys
print(json.dumps([{"id": i, "name": "a%d" % i, "size_in_bytes": 1000000, "created_at": sys.argv[1], "expired": False, "workflow_run": {"id": i, "head_branch": "trunk"}} for i in range(1, 251)]))' "$(ago 100)" > "$FAKE_GH_STATE"
: > "$FAKE_GH_LOG"
out=$(bash "$script" 2>&1)
check "every page is read: 250 listed" grep -q "250 artifacts listed, 250 match" <<< "$out"
out=$(bash "$script" --yes 2>&1)
check "every page is deleted: none left" [ -z "$(left)" ]
check "250 MB freed" grep -q "Deleted 250 artifacts: 250.0 MB freed" <<< "$out"

# 5. A deletion that fails: the others go on, and it ends 1.
standard; out=$(FAKE_GH_FAIL=3 bash "$script" --yes 2>&1); rc=$?
check "a failed deletion ends 1" [ "$rc" = 1 ]
check "the others are deleted" [ "$(left)" = "3 5 6 7" ]
check "it counts only what was deleted" grep -q "Deleted 3 artifacts: 500.0 MB freed" <<< "$out"

# 6. Arguments it refuses before calling gh at all.
for bad in "--older-than abc" "--older-than -1" "-R notarepo" "-R a/b/c" "--name (" "--bogus" "--older-than"; do
  standard
  # shellcheck disable=SC2086
  bash "$script" $bad > /dev/null 2>&1; rc=$?
  check "refuses $bad with 2, calling nothing" [ "$rc" = 2 ] && [ ! -s "$FAKE_GH_LOG" ] && [ "$(left)" = "1 2 3 4 5 6 7" ]
done

# 7. A listing that fails stops it before anything is deleted.
standard; FAKE_GH_REPO=not/this bash "$script" --yes > /dev/null 2>&1; rc=$?
check "a failed listing ends non-zero" [ "$rc" != 0 ]
check "and deletes nothing" [ "$(left)" = "1 2 3 4 5 6 7" ]

echo "$n checks, $fails failed"
[ "$fails" = 0 ]

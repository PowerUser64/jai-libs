#!/usr/bin/env bash
# xcodes.sh [<folder with Xcodes>]: for build-new.yml, on macOS. Says for each installed Xcode whether its libclang has what Jacket's Bindings_Generator needs, and selects the newest that has it, for the
# steps that follow. If none has it they get NO_GENERATOR_HERE, with which check.py and compare.py expect that `generate` says so.
set -euo pipefail
usual=clang_createIndex needed=clang_getFullyQualifiedName     # as in build_new/generated_files.jai
where=${1:-/Applications}
in_file() { LC_ALL=C grep -qaF "$2" "$1" && echo yes || echo no; }      # as the build looks for it
# The linker of that Xcode decides, as it does for a generator.
links() { echo "int $2(void); int main(void) { return $2(); }" | DEVELOPER_DIR=$1 cc -x c - -x none "$3" -o "$work/a.out" > "$work/said" 2>&1 && echo yes || echo no; }
work=$(mktemp -d)
echo "selected: $(xcode-select -p)"
best= disagree=0 seen=" "
for x in $(ls -d "$where"/Xcode*.app | sort -V); do
    x=$(cd "$x" && pwd -P)
    case "$seen" in *" $x "*) continue;; esac
    seen="$seen$x "
    developer=$x/Contents/Developer
    library=$developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/libclang.dylib
    if [ ! -f "$library" ]; then echo "$x: no libclang"; continue; fi
    can=$(links "$developer" $usual "$library")
    if [ "$can" = no ]; then echo "$x: nothing links with its libclang:"; cat "$work/said"; fi
    has=$(links "$developer" $needed "$library")
    echo "$x: $usual links: $can, $needed links: $has. In the file: $(in_file "$library" $usual), $(in_file "$library" $needed)"
    # Then the build can't tell why a generator doesn't link, or would tell something that isn't so.
    if [ "$can$(in_file "$library" $usual)" != yesyes ] || [ "$has" != "$(in_file "$library" $needed)" ]; then echo "FAIL what links and what the build finds in the file disagree"; disagree=1; fi
    if [ "$can$has" = yesyes ]; then best=$developer; fi
done
# First for the steps that follow, so that they say something also when this one fails.
if [ -n "$best" ]; then
    echo "generators can run with $best"
    sudo xcode-select -s "$best"
    echo "DEVELOPER_DIR=$best" >> "$GITHUB_ENV"
else
    echo "no Xcode here has it"
    echo "NO_GENERATOR_HERE=1" >> "$GITHUB_ENV"
fi
exit $disagree

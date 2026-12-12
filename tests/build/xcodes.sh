#!/usr/bin/env bash
# xcodes.sh [<folder with Xcodes>]: for build-new.yml, on macOS. Says for each installed Xcode whether its libclang has what Jacket's Bindings_Generator needs, and selects the newest that has it, for the
# steps that follow. If none has it they get NO_GENERATOR_HERE, with which check.py and compare.py expect that `generate` says so.
set -euo pipefail
usual=clang_createIndex needed=clang_getFullyQualifiedName     # as in build_new/generated_files.jai
where=${1:-/Applications}
in_file() { LC_ALL=C grep -qaF "$2" "$1" && echo yes || echo no; }      # as the build looks for it
exported() { { nm -gU "$1" 2>/dev/null || true; } | grep -c " _$2\$" | sed 's/^0$/no/; s/^[1-9].*/yes/' || true; }
selected=$(xcode-select -p)
echo "selected: $selected"
best= wrong=0 seen=" "
for x in $(ls -d "$where"/Xcode*.app | sort -V); do
    x=$(cd "$x" && pwd -P)
    case "$seen" in *" $x "*) continue;; esac
    seen="$seen$x "
    library=$x/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/libclang.dylib
    if [ ! -f "$library" ]; then echo "$x: no libclang"; continue; fi
    has=$(exported "$library" $needed)
    echo "$x: exports $usual: $(exported "$library" $usual), $needed: $has. In the file: $(in_file "$library" $usual), $(in_file "$library" $needed)"
    # Otherwise what's found means nothing, or the build would say something else than is so.
    if [ "$(exported "$library" $usual)$(in_file "$library" $usual)" != yesyes ] || [ "$has" != "$(in_file "$library" $needed)" ]; then echo "FAIL the two ways to look disagree"; wrong=1; fi
    if [ "$has" = yes ]; then best=$x/Contents/Developer; fi
done
[ $wrong = 0 ]
if [ -n "$best" ]; then
    echo "generators can run with $best"
    sudo xcode-select -s "$best"
    echo "DEVELOPER_DIR=$best" >> "$GITHUB_ENV"
else
    echo "no Xcode here has it"
    echo "NO_GENERATOR_HERE=1" >> "$GITHUB_ENV"
fi

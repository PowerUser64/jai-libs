#!/usr/bin/env bash
# Puts together the kit that goes to the machine with the official compiler, from one commit of this repository:
#
#   bash tests/official/libs/assemble.sh [--no-models] [--streaming] <commit> <new folder>
#
# The folder then needs no network and no Jacket. The same commit and options give the same files, byte for byte (compare
# SHA256SUMS). What isn't in the repository is downloaded and checked against the checksums the commit pins:
#   BLAKE3's, libebur128's and SQLite's C sources bindings/*/tools/build_libs.jai
#   sherpa-onnx's published static archive      bindings/sherpa-onnx/tools/prebuilts.sha256
#   the voice and speech models                 bindings/sherpa-onnx/tools/fetch_model.jai
# Downloads are kept in KIT_CACHE (default: ${TMPDIR:-/tmp}/jai-libs-kit-cache), named by checksum.
#
# --no-models leaves the models out (30 MB less), so what needs one is skipped. --streaming adds the streaming recognizer (44 MB).
# Needs git, curl, GNU tar, gzip, unzip, sha256sum, sed, grep, awk, and binutils' ar and readelf.
set -euo pipefail
export LC_ALL=C
die() { echo "assemble.sh: $*" >&2; exit 1; }

models="vad offline"
while [ $# -gt 0 ]; do case "$1" in
    --no-models) models=""; shift;;
    --streaming) models="$models online"; shift;;
    --*) die "unknown option $1";;
    *) break;;
esac; done
[ $# -eq 2 ] || die "usage: assemble.sh [--no-models] [--streaming] <commit> <new folder>"
repo=$(cd "$(dirname "$0")/../../.." && pwd)
commit=$(git -C "$repo" rev-parse --verify "$1^{commit}") || die "no such commit: $1"
[ ! -e "$2" ] || die "$2 exists already"
mkdir -p "$2"; kit=$(cd "$2" && pwd)
cache=${KIT_CACHE:-${TMPDIR:-/tmp}/jai-libs-kit-cache}; mkdir -p "$cache"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

show() { git -C "$repo" show "$commit:$1"; }
# fetch <url> <sha256>: prints the path of the checked download.
fetch() {
    local file="$cache/$2"
    if ! [ -f "$file" ] || ! echo "$2  $file" | sha256sum -c --status; then
        curl -fsSL --retry 3 -o "$file.part" "$1" || die "can't download $1"
        echo "$2  $file.part" | sha256sum -c --status || die "$1 doesn't have the pinned checksum"
        mv "$file.part" "$file"
    fi
    echo "$file"
}
constant() { show "$1" | sed -n "s/^$2 *:: *\"\\(.*\\)\";.*/\\1/p"; }

# 1. The kit's own files.
git -C "$repo" archive "$commit" tests/official/libs | tar -x -C "$work"
cp -R "$work/tests/official/libs/." "$kit/"
command rm "$kit/assemble.sh"
# The questions that still have something to say: the kit itself uses both answers. The others were answered in round 7.
for question in "$kit"/questions/*.jai; do
    case "$(basename "$question" .jai)" in
        glibc_version|import_testing) ;;
        # The plugin stage's.
        atomics_without_context|code_in_pushed_context|insert_load|methods_from_text|mxcsr_asm|mxcsr_intrinsic|plugin_struct_members|run_returns_nested) ;;
        *) command rm "$question" ;;
    esac
done
show LICENSE > "$kit/licenses/jai-libs-LICENSE"
show NOTICE > "$kit/licenses/jai-libs-NOTICE"

# 2. The libraries: modules, examples, tests and licenses, without what only maintainers or Jacket use.
for lib in bindings/sherpa-onnx libs/midi bindings/ebur128 bindings/blake3 bindings/sqlite; do
    git -C "$repo" archive "$commit" "$lib" | tar -x -C "$work"
    name=$(basename "$lib"); from="$work/$lib"
    mkdir -p "$kit/libs/$name"
    command rm -rf "$from/tools" "$from/vendor/include" "$from/tests/compile_fail" "$from/examples/audio_plugin_events" \
        "$from/jacket.toml" "$from/jai-libs.toml" "$from/.gitignore" "$from/README.md"
    # Nested modules, and what only Jacket can compile: Jacket's own JSON module to compare with, and `#import "x/c"` for the library's own module.
    command rm -rf "$from"/orm/tests/compile_fail "$from"/orm/tests/fail_support "$from"/orm/tests/no_check_library "$from"/orm/tests/vectors_not_enabled \
        "$from"/orm/tests/vector*.jai "$from"/orm/json/tests/compare.jai "$from"/orm/tests/json_beside_jackets "$from"/tests/raw_module_by_path.jai "$from"/vector/tests "$from"/examples/vectors.jai
    cp -R "$from/." "$kit/libs/$name/"
done

# The plugin stage: audio-plugin, with its gain example, and what it imports.
for lib in libs/audio-plugin libs/dsp libs/font bindings/clap bindings/vst3 bindings/lv2; do
    git -C "$repo" archive "$commit" "$lib" | tar -x -C "$work"
    name=$(basename "$lib"); from="$work/$lib"
    mkdir -p "$kit/libs/$name"
    [ "$name" != audio-plugin ] || { mv "$from/examples/gain" "$work/gain"; command rm -rf "$from/examples" "$from/au" "$from/standalone"; mkdir "$from/examples"; mv "$work/gain" "$from/examples/gain"; }
    command rm -rf "$from/tools" "$from/tests" "$from/benches" "$from/vendor/include" "$from/jacket.toml" "$from/jai-libs.toml" "$from/.gitignore" "$from/README.md"
    cp -R "$from/." "$kit/libs/$name/"
done

# The generator stage: our scripts as they were before they called tools/translate, which needs Jacket's compiler API; the headers as committed (their licenses are in libs/*/vendor/licenses), and their versions.
scripts_commit=af17ec19ffbd35192517a7a023940252fbd6c733
for lib in sherpa-onnx ebur128; do
    mkdir -p "$kit/generate/$lib/tools" "$kit/generate/$lib/vendor/include"
    git -C "$repo" show "$scripts_commit:bindings/$lib/tools/generate.jai" > "$kit/generate/$lib/tools/generate.jai"
    for header in $(git -C "$repo" ls-tree --name-only "$commit" "bindings/$lib/vendor/include/"); do
        show "$header" > "$kit/generate/$lib/vendor/include/$(basename "$header")"
        echo "$lib $(constant "bindings/$lib/tools/build_libs.jai" VERSION), $(basename "$header")" >> "$kit/generate/$lib/HEADER_VERSION"
    done
done

# 3. C sources, as text.
mkdir -p "$kit/sources/blake3" "$kit/sources/ebur128" "$kit/sources/sqlite" "$work/c"
zip=$(fetch "$(constant bindings/blake3/tools/build_libs.jai URL)" "$(constant bindings/blake3/tools/build_libs.jai SHA256)")
unzip -q "$zip" -d "$work/c"
for f in blake3.c blake3_dispatch.c blake3_portable.c blake3.h blake3_impl.h; do cp "$work"/c/BLAKE3-*/c/$f "$kit/sources/blake3/"; done
tgz=$(fetch "$(constant bindings/ebur128/tools/build_libs.jai URL)" "$(constant bindings/ebur128/tools/build_libs.jai SHA256)")
tar -xzf "$tgz" -C "$work/c"
for f in ebur128.c ebur128.h queue/sys/queue.h; do cp "$work"/c/libebur128-*/ebur128/$f "$kit/sources/ebur128/"; done
zip=$(fetch "$(constant bindings/sqlite/tools/build_libs.jai URL)" "$(constant bindings/sqlite/tools/build_libs.jai SHA256)")
unzip -q "$zip" -d "$work/c"
for f in sqlite3.c sqlite3.h; do cp "$work"/c/sqlite-amalgamation-*/$f "$kit/sources/sqlite/"; done

# 4. sherpa-onnx's archive, still packed. The one binary that isn't data.
version=$(constant bindings/sherpa-onnx/tools/fetch.jai VERSION)
sum=$(show bindings/sherpa-onnx/tools/prebuilts.sha256 | sed -n 's/^\([0-9a-f]*\)  sherpa-onnx-linux-x64.tar.gz$/\1/p')
mkdir -p "$kit/archives" "$work/sherpa"
published=$(fetch "https://github.com/PowerUser64/jai-libs/releases/download/sherpa-onnx-$version/sherpa-onnx-linux-x64.tar.gz" "$sum")
# The published file has the packer's user name in its headers, and the whole binding. Only the library goes in, with neutral headers.
library=sherpa-onnx/lib/linux-x64/libsherpa-onnx.a
tar -xzf "$published" -C "$work/sherpa" "$library"
from="from the release file with sha256 $sum"

# Up to 2.0.3-5 the archive's one object says it needs an executable stack, which lld refuses (round 7). Nothing in it does: ONNX Runtime's
# assembly files lack the note that says so. The note's flags are one number in the object's section table, so clearing it changes one byte.
clear_stack_mark() { # <archive>: prints the byte's position, counted from 1 as cmp does, or nothing if there was no mark
    local archive=$1 object="$work/object" name at size table index flags old
    [ "$(ar t "$archive" | wc -l)" = 1 ] || die "$archive has more than one object"
    read -r name at <<< "$(ar tO "$archive")"; at=$((at))
    size=$(ar tv "$archive" | awk '{ print $3 }')
    tail -c +$((at + 1)) "$archive" | head -c "$size" > "$object"
    table=$(readelf -hW "$object" | sed -n 's/.*Start of section headers: *\([0-9]*\) .*/\1/p')
    index=$(readelf -SW "$object" | sed -n 's/^ *\[ *\([0-9]*\)\] \.note\.GNU-stack .*/\1/p')
    [ -n "$table" ] && [ -n "$index" ] || die "$name has no .note.GNU-stack"
    flags=$((at + table + index * 64 + 8))   # sh_flags of an Elf64_Shdr; 4 is SHF_EXECINSTR
    old=$(od -An -tu1 -j "$flags" -N 1 "$archive" | tr -d ' ')
    [ "$old" != 0 ] || return 0
    [ "$old" = 4 ] || die "unexpected flags $old on .note.GNU-stack"
    printf '\0' | dd of="$archive" bs=1 seek="$flags" conv=notrunc status=none
    echo $((flags + 1))
}
cp "$work/sherpa/$library" "$work/as_published.a"
mark=$(clear_stack_mark "$work/sherpa/$library") || exit 1
if [ -n "$mark" ]; then
    differences=$(cmp -l "$work/as_published.a" "$work/sherpa/$library" | awk '{ print $1, $2, $3 }' || true)
    [ "$differences" = "$mark 4 0" ] || die "more than the executable-stack mark changed: $differences"
    from="$from, whose copy has sha256 $(sha256sum "$work/as_published.a" | cut -d' ' -f1). One byte differs, byte $mark, 4 there and 0 here: the mark that asks for an executable stack"
fi
tar -c --format=ustar --owner=0 --group=0 --numeric-owner --mtime=@0 --mode=644 -C "$work/sherpa" "$library" |
    gzip -9n > "$kit/archives/sherpa-onnx-linux-x64.tar.gz"
echo "$(sha256sum "$work/sherpa/$library" | cut -d' ' -f1)  $library, $from" > "$kit/archives/FROM.txt"

# 5. Models, by the URLs and checksums in fetch_model.jai.
for model in $models; do
    show bindings/sherpa-onnx/tools/fetch_model.jai | sed -n "/^    \\.{ \"$model\",/,/^    \\] },/p" |
        sed -n 's/^        \.{ "\(.*\)", "\([0-9a-f]\{64\}\)", "\(.*\)" },$/\1 \2 \3/p' > "$work/files"
    [ -s "$work/files" ] || die "no model named $model in fetch_model.jai"
    while read -r url sum path; do
        mkdir -p "$kit/models/$(dirname "$path")"
        cp "$(fetch "$url" "$sum")" "$kit/models/$path"
    done < "$work/files"
done

# 6. Nothing from this machine, no stray build output, and the checksums.
find "$kit" -type f -exec chmod 644 {} +
bad=$(grep -rIlE '(^|[^A-Za-z0-9.])/(home|Users|projects)/[A-Za-z]' "$kit" --include='*.jai' --include='*.c' --include='*.h' --include='*.md' --include='*.txt' --exclude-dir=licenses \
    --exclude=sqlite3.c --exclude=sqlite3.h || true)    # SQLite's comments have examples with /home/fred/, and its zip is checked above.
[ -z "$bad" ] || die "these files name a folder of somebody's machine: $bad"
bad=$(find "$kit" -type f \( -name '*.a' -o -name '*.so' -o -name '*.o' -o -name '*.exe' -o -name '*.bin' \))
[ -z "$bad" ] || die "compiled files in the kit: $bad"
echo "$commit" > "$kit/COMMIT"
(cd "$kit" && find . -type f ! -name SHA256SUMS | sort | xargs -d '\n' sha256sum > SHA256SUMS)
echo "assemble.sh: $kit, from $commit"
echo "assemble.sh: $(find "$kit" -type f | wc -l) files, $(du -sb --apparent-size "$kit" | cut -f1) bytes"
echo "assemble.sh: SHA256SUMS has $(sha256sum "$kit/SHA256SUMS" | cut -d' ' -f1)"

#!/usr/bin/env bash
# Puts together the kit that goes to the machine with the official compiler, from one commit of this repository:
#
#   bash tests/official/libs/assemble.sh [--no-models] [--rebuilt <folder>] <commit> <new folder>
#
# The folder then needs no network and no Jacket. The same commit gives the same files (compare SHA256SUMS). libraries.txt names the
# libraries, the most wanted first, and what each needs of the others. What isn't in the repository is downloaded and checked against checksums the commit pins:
#   the published static archives      <library>/tools/prebuilts.sha256
#   whisper's model and recording      bindings/whisper/tools/fetch_model.jai
#   three of sherpa-onnx's models      bindings/sherpa-onnx/tools/fetch_model.jai
# rebuilt_archives.txt names the archives that differ from the published ones, and aren't published yet. They come from the --rebuilt folder, as
# <folder>/<library>/lib<library>.a, and are checked against that file too. FROM.txt and NOTICE.txt say so for each.
# sources.txt names the libraries that come from another commit than the kit's. left_out.txt names every test file and example that isn't tried, with the reason: they're taken
# out here. A library folder that's neither in libraries.txt nor there stops this script, and the kit's check of itself compares all the files once more (INVENTORY.txt).
# Downloads are kept in KIT_CACHE (default: ${TMPDIR:-/tmp}/jai-libs-kit-cache), named by checksum.
#
# Rounds 6 to 8, with sherpa-onnx and the bindings generator, came from this script at 37cc3e2 and 5e15280.
# Needs git, curl, GNU tar, gzip, sha256sum, sed, grep and python3.
set -euo pipefail
export LC_ALL=C
die() { echo "assemble.sh: $*" >&2; exit 1; }
models=yes rebuilt=
[ "${1:-}" != --no-models ] || { models=no; shift; }
[ "${1:-}" != --rebuilt ] || { rebuilt=$(cd "$2" && pwd); shift 2; }
[ $# -eq 2 ] || die "usage: assemble.sh [--no-models] [--rebuilt <folder>] <commit> <new folder>"
repo=$(cd "$(dirname "$0")/../../.." && pwd)
commit=$(git -C "$repo" rev-parse --verify "$1^{commit}") || die "no such commit: $1"
[ ! -e "$2" ] || die "$2 exists already"
mkdir -p "$2"; kit=$(cd "$2" && pwd)
cache=${KIT_CACHE:-${TMPDIR:-/tmp}/jai-libs-kit-cache}; mkdir -p "$cache"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

show() { git -C "$repo" show "$commit:$1"; }
for list in libraries sources left_out chosen_tests rebuilt_archives; do git -C "$repo" cat-file -e "$commit:tests/official/libs/$list.txt" 2>/dev/null || die "$commit has no tests/official/libs/$list.txt"; done
# The commit that a library comes from, and one of its files.
source_of() { local c; c=$(show tests/official/libs/sources.txt | awk -v l="$1" '$1 == l { print $2 }'); echo "${c:-$commit}"; }
show_of() { git -C "$repo" show "$(source_of "$1"):$1/$2"; }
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
manifest() { show_of "$1" jai-libs.toml | sed -n "s/^$2 *= *\"\\(.*\\)\".*/\\1/p"; }

# 1. The kit's own files. Of the questions, the ones still open, and the two that the kit itself uses.
git -C "$repo" archive "$commit" tests/official/libs .github/exec-stack | tar -x -C "$work"
cp -R "$work/tests/official/libs/." "$kit/"
command rm "$kit/assemble.sh"
for question in "$kit"/questions/*.jai; do
    case "$(basename "$question" .jai)" in
        glibc_version|import_testing) ;;
        # The form of raw.jai that the bindings have, and names in the generated modules.
        raw_*|import_path_in_run|foreign_parameter_names|member_of_an_alias) ;;
        # What audio-plugin depends on.
        atomics_without_context|code_in_pushed_context|insert_load|methods_from_text|mxcsr_asm|mxcsr_intrinsic|plugin_struct_members|run_returns_nested) ;;
        *) command rm "$question" ;;
    esac
done
command rm -r "$kit/nan_blind.jai" "$kit/questions/modules/trial_lib" "$kit/questions/modules/trial_named" "$kit/questions/modules/Trial_Outer"
for copy in modules other; do
    cmp -s <(show bindings/zstd/raw.jai | sed 's/zstd/trial_raw/g') "$kit/questions/$copy/trial_raw/raw.jai" || die "questions/$copy/trial_raw/raw.jai isn't the bindings' raw.jai"
done
mkdir -p "$kit/licenses" "$kit/archives" "$kit/libs"
show LICENSE > "$kit/licenses/jai-libs-LICENSE"
show NOTICE > "$kit/licenses/jai-libs-NOTICE"
notice="$kit/licenses/NOTICE.txt"
{
    echo "What this kit contains, and under which terms"
    echo
    echo "The kit's own files (run_libs.jai, plugin.jai, plugin/, testing/, stubs/, questions/, selftest/, csrc/) are part of jai-libs: MIT, see jai-libs-LICENSE and"
    echo "jai-libs-NOTICE. So is the Jai code of each library in libs/, except where its line below says otherwise."
    echo
    echo "archives/*.tar.gz are static libraries for Linux x64, each packed on its own with neutral headers. They're the ones that jai-libs publishes, byte for"
    echo "byte as released, except those marked NOT PUBLISHED below (archives/FROM.txt has the checksums). They're upstream's code, under upstream's licenses, whose texts are in the"
    echo "library's folder. Where a license asks for source, it's on the release page named, beside the library."
} > "$notice"

# 2. The libraries: modules, examples, tests and licenses, without what only maintainers or Jacket use. And their archives.
[ -s "$kit/libraries.txt" ] || die "no libraries.txt in $commit"
folders=$(git -C "$repo" ls-tree -d --name-only "$commit" bindings/ libs/ ports/)
tried=$(cut -d' ' -f1 "$kit/libraries.txt" | cut -d/ -f1,2 | sort -u)
for lib in $folders; do
    grep -qx "$lib" <<< "$tried" || grep -q "^$(basename "$lib") \. ." "$kit/left_out.txt" || die "$lib has no entry in libraries.txt, and left_out.txt doesn't say why"
done
for lib in $tried; do
    grep -qx "$lib" <<< "$folders" || die "libraries.txt names $lib, which isn't a folder of the repository"
    name=$(basename "$lib"); from="$work/$lib"; source=$(source_of "$lib")
    git -C "$repo" cat-file -e "$source^{commit}" || die "$lib comes from $source, which isn't in this clone"
    git -C "$repo" archive "$source" "$lib" | tar -x -C "$work"
    # Every file or folder in a folder called tests, examples or benches, as <library or module> <path in it>.
    (cd "$work" && cd "$(dirname "$lib")" && find "$name" \( -name tests -o -name examples -o -name benches \) -type d -prune | sort | while read -r d; do
        module=$(dirname "$d")
        for f in "$d"/*; do
            path=${f#"$module"/}
            if [ -d "$f" ]; then find "$f" -name '*.jai' -o -name '*.py' -o -name '*.c' | grep -q . || continue; path=$path/
            else case "$f" in *.jai|*.py|*.c) ;; *) continue;; esac; fi
            echo "$module $path"
        done
    done) >> "$kit/INVENTORY.txt"
    # What isn't tried, with its file beside it if it has one.
    while read -r module path reason; do
        case "$module" in "$name"|"$name"/*) ;; *) continue;; esac
        [ -e "$work/$(dirname "$lib")/$module/$path" ] || die "left_out.txt has $module $path, which isn't there"
        command rm -rf "${work:?}/$(dirname "$lib")/$module/$path"
    done < <(grep -vE '^(#|\+|$)' "$kit/left_out.txt")
    command rm -rf "$from/tools" "$from/vendor/include" "$from/jacket.toml" "$from/jai-libs.toml" "$from/.gitignore" "$from/README.md"
    cp -R "$from" "$kit/libs/$name"
    { echo; echo "libs/$name: $(manifest "$lib" license)"; } >> "$notice"
    [ "$source" = "$commit" ] || echo "libs/$name comes from commit $source, branch $(awk -v l="$lib" '$1 == l { print $3 }' "$kit/sources.txt")" >> "$kit/archives/FROM.txt"
    if show_of "$lib" jai-libs.toml | grep -q '^archive *='; then
        library=$name/lib/linux-x64/lib$name.a
        [ "$name" != sqlite ] || library=sqlite/lib/linux-x64/libsqlite3.a
        mkdir -p "$work/unpacked"
        # The release that the checksums are of. A library's next version may reuse an archive, before it's out itself.
        version=$(show_of "$lib" tools/prebuilts.sha256 | sed -n "s/^[0-9a-f]*  $name-\\(.*\\)\\.json\$/\\1/p")
        [ -n "$version" ] || die "$lib/tools/prebuilts.sha256 doesn't say which version it's of"
        sum=$(show_of "$lib" tools/prebuilts.sha256 | sed -n "s/^\\([0-9a-f]*\\)  $name-linux-x64.tar.gz\$/\\1/p")
        [ -n "$sum" ] || die "$name has no published linux-x64 archive"
        new=$(show tests/official/libs/rebuilt_archives.txt | sed -n "s/^\\([0-9a-f]\\{64\\}\\)  $name  .*/\\1/p")
        if [ -n "$new" ]; then
            [ -n "$rebuilt" ] || die "$name's archive isn't the published one: name the folder that has it with --rebuilt"
            echo "$new  $rebuilt/$name/lib$name.a" | sha256sum -c --status || die "$rebuilt/$name/lib$name.a doesn't have the checksum in rebuilt_archives.txt"
            why=$(show tests/official/libs/rebuilt_archives.txt | sed -n "s/^$new  $name  //p")
            mkdir -p "$(dirname "$work/unpacked/$library")"; cp "$rebuilt/$name/lib$name.a" "$work/unpacked/$library"
            from_text="NOT PUBLISHED: $why The published one is in the release file with sha256 $sum"
            notice_text="archives/$name-linux-x64.tar.gz is NOT PUBLISHED: $why It's built from the same upstream source as https://github.com/PowerUser64/jai-libs/releases/tag/$name-$version"
        else
            published=$(fetch "https://github.com/PowerUser64/jai-libs/releases/download/$name-$version/$name-linux-x64.tar.gz" "$sum")
            tar -xzf "$published" -C "$work/unpacked" "$library"
            from_text="from the release file with sha256 $sum"
            notice_text="archives/$name-linux-x64.tar.gz is from https://github.com/PowerUser64/jai-libs/releases/tag/$name-$version"
        fi
        python3 "$work/.github/exec-stack/check.py" "$work/unpacked/$library" > /dev/null || die "$library asks for an executable stack"
        # Packing the large ones takes a minute each, so what was packed is kept beside the downloads, by the library's checksum.
        packed="$cache/packed-$(sha256sum "$work/unpacked/$library" | cut -d' ' -f1).tar.gz"
        if ! [ -f "$packed" ] || [ "$(tar -xzOf "$packed" "$library" | sha256sum | cut -d' ' -f1)" != "$(sha256sum "$work/unpacked/$library" | cut -d' ' -f1)" ]; then
            tar -c --format=ustar --owner=0 --group=0 --numeric-owner --mtime=@0 --mode=644 -C "$work/unpacked" "$library" | gzip -9n > "$packed.part" && mv "$packed.part" "$packed"
        fi
        cp "$packed" "$kit/archives/$name-linux-x64.tar.gz"
        command rm "$work/unpacked/$library"
        echo "$(tar -xzOf "$packed" "$library" | sha256sum | cut -d' ' -f1)  $library, $from_text" >> "$kit/archives/FROM.txt"
        echo "    $notice_text" >> "$notice"
    fi
    (cd "$kit" && find "libs/$name" -type f | grep -iE 'licen|copying|notice|OFL' | sort | sed 's/^/    /') >> "$notice" || true
done

# 3. Whisper's model and recording, by the URLs and checksums in fetch_model.jai.
if [ $models = yes ]; then
    mkdir -p "$kit/models/whisper"
    show bindings/whisper/tools/fetch_model.jai | sed -n 's/^    \.{"\(.*\)", "\([0-9a-f]\{64\}\)", "\(.*\)"},$/\1 \2 \3/p' > "$work/files"
    [ "$(wc -l < "$work/files")" = 2 ] || die "fetch_model.jai isn't as expected"
    while read -r url sum path; do cp "$(fetch "$url" "$sum")" "$kit/models/whisper/$path"; done < "$work/files"
    cp "$(fetch https://raw.githubusercontent.com/openai/whisper/v20250625/LICENSE "$(show tests/official/libs/openai-whisper-license.sha256 | cut -d' ' -f1)")" "$kit/licenses/openai-whisper-LICENSE"
    {
        echo; echo "models/whisper/ggml-tiny.en.bin: OpenAI's Whisper tiny.en, whose README says that \"code and model weights are released under the MIT License\""
        echo "(openai-whisper-LICENSE), converted by whisper.cpp's authors, whose page says license: mit: https://huggingface.co/ggerganov/whisper.cpp"
        echo; echo "models/whisper/jfk.wav: samples/jfk.wav of whisper.cpp 1.9.6: 11 seconds of John F. Kennedy's inaugural address of 1961, a work of the US government"
        echo; echo "The licenses of the model were checked at those pages on 2026-12-11. llama has no model here: the page of the small ones it's tested with names no license."
    } >> "$notice"

    # sherpa-onnx's, in the same way. Not its models for keywords (only somebody who re-hosts them states a license), speakers and text to speech (their pages state none).
    for model in vad offline online; do
        show bindings/sherpa-onnx/tools/fetch_model.jai | sed -n "/^    \\.{ \"$model\",/,/^    \\] },/p" | sed -n 's/^        \.{ "\(.*\)", "\([0-9a-f]\{64\}\)", "\(.*\)" },$/\1 \2 \3/p' > "$work/files"
        [ -s "$work/files" ] || die "sherpa-onnx's fetch_model.jai has no model named $model"
        while read -r url sum path; do
            mkdir -p "$kit/models/sherpa-onnx/$(dirname "$path")"
            cp "$(fetch "$url" "$sum")" "$kit/models/sherpa-onnx/$path"
        done < "$work/files"
    done
    cat >> "$notice" <<'END'

models/sherpa-onnx/silero_vad_v5.onnx: Silero VAD v5, MIT (silero-vad-LICENSE). It is files/silero_vad.onnx at tag v5.0 of https://github.com/snakers4/silero-vad,
byte for byte; the LICENSE file there at that tag is the MIT license.

models/sherpa-onnx/sherpa-onnx-zipformer-small-en-2023-06-26/ (*.onnx, tokens.txt): Apache-2.0, as its page says:
https://huggingface.co/csukuangfj/sherpa-onnx-zipformer-small-en-2023-06-26 (license: apache-2.0). The text is libs/sherpa-onnx/vendor/licenses/sherpa-onnx-LICENSE.

models/sherpa-onnx/sherpa-onnx-streaming-zipformer-en-20M-2023-02-17/ (*.onnx, tokens.txt): Apache-2.0, as its page says:
https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-en-20M-2023-02-17 (license: apache-2.0). The text is the same.

models/sherpa-onnx/*/test_wavs/: three recordings and their transcripts from LibriSpeech, a corpus of read English speech prepared by Vassil Panayotov with the assistance
of Daniel Povey, from LibriVox audiobooks. CC BY 4.0, as https://www.openslr.org/12 says; the license is at https://creativecommons.org/licenses/by/4.0/. They come from
the models' pages: 0.wav is recording 1089-134686-0001, 1.wav is 1221-135766-0001 and 8k.wav is 1221-135766-0002. They have been converted to WAV, and 8k.wav to 8000 Hz.

The licenses of these were checked at those pages on 2026-12-11. sherpa-onnx's models for keywords, speakers and text to speech aren't here: no page of their makers that
can be read states a license.
END
fi
command rm -f "$kit/openai-whisper-license.sha256" "$kit/rebuilt_archives.txt"
echo "$folders" > "$kit/FOLDERS.txt"

# 4. Nothing from this machine, no stray build output, and the checksums.
find "$kit" -type f -exec chmod 644 {} +
bad=$(grep -rIlE '(^|[^A-Za-z0-9.])/(home|Users|projects)/[A-Za-z]' "$kit" --include='*.jai' --include='*.c' --include='*.h' --include='*.md' --include='*.txt' --exclude-dir=licenses || true)
[ -z "$bad" ] || echo "assemble.sh: these files name a folder that could be somebody's: $bad" >&2
bad=$(find "$kit" -type f \( -name '*.a' -o -name '*.so' -o -name '*.o' -o -name '*.exe' \))
[ -z "$bad" ] || die "compiled files in the kit: $bad"
echo "$commit" > "$kit/COMMIT"
(cd "$kit" && find . -type f ! -name SHA256SUMS | sort | xargs -d '\n' sha256sum > SHA256SUMS)
echo "assemble.sh: $kit, from $commit"
echo "assemble.sh: $(find "$kit" -type f | wc -l) files, $(du -sb --apparent-size "$kit" | cut -f1) bytes"
echo "assemble.sh: SHA256SUMS has $(sha256sum "$kit/SHA256SUMS" | cut -d' ' -f1)"

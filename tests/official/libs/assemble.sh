#!/usr/bin/env bash
# Puts together the kit that goes to the machine with the official compiler, from one commit of this repository:
#
#   bash tests/official/libs/assemble.sh [--no-models] <commit> <new folder>
#
# The folder then needs no network and no Jacket. The same commit gives the same files (compare SHA256SUMS). libraries.txt names the
# libraries, the most wanted first, and what each needs of the others. What isn't in the repository is downloaded and checked against checksums the commit pins:
#   the published static archives      <library>/tools/prebuilts.sha256
#   whisper's model and recording      bindings/whisper/tools/fetch_model.jai
# Downloads are kept in KIT_CACHE (default: ${TMPDIR:-/tmp}/jai-libs-kit-cache), named by checksum.
#
# Rounds 6 to 8, with sherpa-onnx and the bindings generator, came from this script at 37cc3e2 and 5e15280.
# Needs git, curl, GNU tar, gzip, sha256sum, sed, grep and python3.
set -euo pipefail
export LC_ALL=C
die() { echo "assemble.sh: $*" >&2; exit 1; }
models=yes
[ "${1:-}" != --no-models ] || { models=no; shift; }
[ $# -eq 2 ] || die "usage: assemble.sh [--no-models] <commit> <new folder>"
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
manifest() { show "$1/jai-libs.toml" | sed -n "s/^$2 *= *\"\\(.*\\)\".*/\\1/p"; }

# 1. The kit's own files. Of the questions, the ones still open, and the two that the kit itself uses.
git -C "$repo" archive "$commit" tests/official/libs .github/exec-stack | tar -x -C "$work"
cp -R "$work/tests/official/libs/." "$kit/"
command rm "$kit/assemble.sh"
for question in "$kit"/questions/*.jai; do
    case "$(basename "$question" .jai)" in
        glibc_version|import_testing) ;;
        raw_module_*) command rm "$question" ;;
        raw_*) ;;
        *) command rm "$question" ;;
    esac
done
mkdir -p "$kit/licenses" "$kit/archives" "$kit/libs"
show LICENSE > "$kit/licenses/jai-libs-LICENSE"
show NOTICE > "$kit/licenses/jai-libs-NOTICE"
notice="$kit/licenses/NOTICE.txt"
{
    echo "What this kit contains, and under which terms"
    echo
    echo "The kit's own files (run_libs.jai, testing/, stubs/, questions/, selftest/, csrc/) are part of jai-libs: MIT, see jai-libs-LICENSE and"
    echo "jai-libs-NOTICE. So is the Jai code of each library in libs/, except where its line below says otherwise."
    echo
    echo "archives/*.tar.gz are static libraries that jai-libs publishes for Linux x64, each packed on its own with neutral headers, and otherwise"
    echo "byte for byte as released (archives/FROM.txt has the checksums). They're upstream's code, under upstream's licenses, whose texts are in the"
    echo "library's folder. Where a license asks for source, it's on the release page named, beside the library."
} > "$notice"

# 2. The libraries: modules, examples, tests and licenses, without what only maintainers or Jacket use. And their archives.
[ -s "$kit/libraries.txt" ] || die "no libraries.txt in $commit"
for lib in $(cut -d' ' -f1 "$kit/libraries.txt") libs/testkit; do
    name=$(basename "$lib"); from="$work/$lib"
    git -C "$repo" archive "$commit" "$lib" | tar -x -C "$work"
    command rm -rf "$from/tools" "$from/vendor/include" "$from/tests/compile_fail" "$from/tests/mutants" "$from/tests/with_ffmpeg.jai" "$from/benches" \
        "$from/jacket.toml" "$from/jai-libs.toml" "$from/.gitignore" "$from/README.md"
    # Example programs in folders of their own belong to Jacket's project tool, or need a library that isn't here.
    if [ -d "$from/examples" ]; then find "$from/examples" -mindepth 1 -maxdepth 1 -type d -exec rm -r {} +; fi
    cp -R "$from" "$kit/libs/$name"
    version=$(manifest "$lib" version)
    { echo; echo "libs/$name: $(manifest "$lib" license)"; } >> "$notice"
    if show "$lib/jai-libs.toml" | grep -q '^archive *='; then
        sum=$(show "$lib/tools/prebuilts.sha256" | sed -n "s/^\\([0-9a-f]*\\)  $name-linux-x64.tar.gz\$/\\1/p")
        [ -n "$sum" ] || die "$name has no published linux-x64 archive"
        published=$(fetch "https://github.com/PowerUser64/jai-libs/releases/download/$name-$version/$name-linux-x64.tar.gz" "$sum")
        library=$name/lib/linux-x64/lib$name.a
        mkdir -p "$work/unpacked"
        tar -xzf "$published" -C "$work/unpacked" "$library"
        python3 "$work/.github/exec-stack/check.py" "$work/unpacked/$library" > /dev/null || die "$library asks for an executable stack"
        tar -c --format=ustar --owner=0 --group=0 --numeric-owner --mtime=@0 --mode=644 -C "$work/unpacked" "$library" | gzip -9n > "$kit/archives/$name-linux-x64.tar.gz"
        echo "$(sha256sum "$work/unpacked/$library" | cut -d' ' -f1)  $library, from the release file with sha256 $sum" >> "$kit/archives/FROM.txt"
        echo "    archives/$name-linux-x64.tar.gz is from https://github.com/PowerUser64/jai-libs/releases/tag/$name-$version" >> "$notice"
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
fi
command rm -f "$kit/openai-whisper-license.sha256"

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

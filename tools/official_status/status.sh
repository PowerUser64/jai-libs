#!/bin/sh
# Asks tools/translate about every library, each in a compiler run of its own, then checks docs/OFFICIAL_STATUS.md. With -write it writes the page. See status.jai.
# Every library's archive has to be here. JAIC names another compiler than `jaic`.
cd "$(dirname "$0")/../.." || exit 1
rm -f tools/official_status/.build/*.report
for manifest in bindings/*/jai-libs.toml libs/*/jai-libs.toml ports/*/jai-libs.toml; do
    library=$(basename "$(dirname "$manifest")")
    echo "---- $library"
    # It fails too when a program of the library doesn't compile, and that's in its report. If there's no answer, status.jai says so.
    "${JAIC:-jaic}" tools/official_status/ask.jai - "$library" || echo "$library: the compiler ended with $?"
done
exec "${JAIC:-jaic}" tools/official_status/status.jai - "$@"

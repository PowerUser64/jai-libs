#!/usr/bin/env -S jaic -interp
// backup_port: a typical small bash script ported line by line. It copies the files matching some patterns into a
// dated backup folder, keeps the newest three backups, and reports what it did. Run with no arguments it backs up
// a sample folder it makes itself; give a folder to back up that instead.
//
// The original:
//
//     #!/usr/bin/env bash
//     set -euo pipefail
//     src=${1:-$(mktemp -d)}
//     dest="$src/.backups/$(date +%Y%m%d-%H%M%S)"
//     mkdir -p "$dest"
//     shopt -s nullglob globstar
//     for f in "$src"/**/*.{conf,txt}; do
//         case "$f" in */.backups/*) continue;; esac
//         rel=${f#"$src"/}
//         mkdir -p "$dest/$(dirname "$rel")"
//         cp "$f" "$dest/$rel"
//     done
//     count=$(find "$dest" -type f | wc -l)
//     ls -1d "$src"/.backups/* | sort -r | tail -n +4 | xargs -r rm -rf
//     echo "backed up $count files to $dest"
//
// What's different: no word splitting, so names with spaces need no quoting; `rm` refuses the home folder or the
// current one whatever the arguments; and a failing step is an error value, handled where it happens.
#import "Basic";
#import "String";
#import,dir "..";

main :: () {
    script_start();
    args := get_command_line_arguments();
    src: string;
    sample_dir: string;
    defer if sample_dir rm(sample_dir, recursive = true);
    if args.count > 1 src = args[1];
    else {
        error: string;
        src, error = make_temp_dir("backup-port-");
        if error die(error);
        sample_dir = src;
        mkdir(tprint("%/etc/app", src), parents = true);
        write_file(tprint("%/etc/app/main.conf", src), "port = 80\n");
        write_file(tprint("%/notes with spaces.txt", src), "remember\n");
        write_file(tprint("%/skip.bin", src), "\x00");
    }

    dest := tprint("%/.backups/%", src, format_date("%Y%m%d-%H%M%S"));
    error := mkdir(dest, parents = true);
    if error die(error);

    count := 0;
    patterns := brace_expand(tprint("%/**/*.{conf,txt}", src));
    for pattern: patterns {
        for f: glob(pattern) {
            if contains(f, "/.backups/") continue;
            rel := slice(f, src.count + 1, f.count - src.count - 1);
            mkdir(tprint("%/%", dest, shell_dirname(rel)), parents = true);
            error = cp(f, tprint("%/%", dest, rel));
            if error die(error);
            count += 1;
        }
    }

    backups, _ := ls(tprint("%/.backups", src), all = true);
    newest_first := sort(backups, reverse = true);
    for newest_first if it_index >= 3 rm(tprint("%/.backups/%", src, it), recursive = true);

    print("backed up % files to %\n", count, dest);
    if args.count <= 1 && count != 2 die("expected 2 files in the sample");
}

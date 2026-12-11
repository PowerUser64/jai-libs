// SPDX-License-Identifier: MIT
// File built-ins, written in Jai so they behave the same everywhere, including Windows. Paths use "/" (Windows
// accepts it). Errors are temporary text, empty on success.

// What [file_info] reports.
Shell_File_Info :: struct {
    exists: bool;
    is_dir: bool;
    is_file: bool;
    is_link: bool;
    size: int;
    modified: Apollo_Time;
}

// `stat`, roughly: what's at `path` (a link's target, except for `is_link`).
file_info :: (path: string) -> Shell_File_Info {
    info: Shell_File_Info;
    _, info.is_link = os_read_link(path);
    dir, found := is_directory(path);
    modtime, size, exists := file_modtime_and_size(path);
    info.exists = found || exists;
    info.is_dir = found && dir;
    info.is_file = info.exists && !info.is_dir;
    info.size = ifx info.is_file then size else 0;
    info.modified = modtime;
    return info;
}

// `test -e`.
exists :: (path: string) -> bool { return file_info(path).exists; }
// `test -f`.
is_file :: (path: string) -> bool { return file_info(path).is_file; }
// `test -d`.
is_dir :: (path: string) -> bool { return file_info(path).is_dir; }
// `test -L`.
is_link :: (path: string) -> bool { _, link := os_read_link(path); return link; }
// `test -x`: on Windows, a file whose extension is in PATHEXT.
is_executable :: (path: string) -> bool { return is_file(path) && os_is_executable(path); }

// `ls`: the names in a folder, sorted by bytes, without "." and "..", and without names starting with "." unless
// `all`. From `context.allocator`; free with [free_lines].
ls :: (dir := ".", all := false) -> [..] string, error: string {
    names: [..] string;
    if !is_dir(dir) return names, tprint("ls %: not a folder", dir);
    Visit :: struct { names: *[..] string; all: bool; }
    v := Visit.{*names, all};
    visit_files(dir, false, *v, (info: *File_Visit_Info, v: *Visit) {
        if info.short_name == "." || info.short_name == ".." return;
        if !v.all && begins_with(info.short_name, ".") return;
        array_add(v.names, copy_string(info.short_name));
    }, visit_files = true, visit_directories = true, follow_directory_symlinks = false);
    quick_sort(names, compare_strings);
    return names, "";
}

// `cat`: the files' contents, one after another, from `context.allocator`.
cat :: (paths: ..string) -> string, error: string {
    builder: String_Builder;
    for paths {
        text, ok := read_entire_file(it);
        if !ok { free_buffers(*builder); return "", tprint("cat %: can't read it", it); }
        append(*builder, text);
        free(text);
    }
    return builder_to_string(*builder), "";
}

// The file's lines, as [split_lines] gives them; free with [free_lines].
read_lines :: (path: string) -> [..] string, error: string {
    text, ok := read_entire_file(path);
    if !ok { empty: [..] string; return empty, tprint("can't read %", path); }
    defer free(text);
    return split_lines(text), "";
}

// `echo text > path`, without the newline unless it's in `text`.
write_file :: (path: string, text: string) -> error: string {
    if !write_entire_file(path, text) return tprint("can't write %", path);
    return "";
}

// `echo text >> path`.
append_file :: (path: string, text: string) -> error: string {
    fd, error := os_open_write(path, true);
    if error return error;
    defer os_close(*fd);
    if !os_write_all(fd, text.data, text.count) return tprint("can't append to %", path);
    return "";
}

// `echo`: the parts with spaces between and a newline.
echo :: (parts: ..string) {
    builder: String_Builder;
    builder.allocator = temp;
    for parts { if it_index append(*builder, " "); append(*builder, it); }
    append(*builder, "\n");
    write_string(builder_to_string(*builder,, temp));
}

// `mkdir`, or with `parents` `mkdir -p` (no error when it exists).
mkdir :: (path: string, parents := false) -> error: string {
    if is_dir(path) return ifx parents then "" else tprint("mkdir %: it already exists", path);
    if exists(path) return tprint("mkdir %: a file is in the way", path);
    if !make_directory_if_it_does_not_exist(path, recursive = parents) return tprint("mkdir %: can't create it", path);
    return "";
}

// `touch`: creates an empty file, or sets an existing one's modification time to now.
touch :: (path: string) -> error: string {
    if !exists(path) return write_file(path, "");
    if !os_set_modification_time_to_now(path) return tprint("touch %: can't set its time", path);
    return "";
}

// `ln -s target link`. On Windows this needs Developer Mode or an administrator.
ln_s :: (target: string, link: string) -> error: string {
    return os_symlink(target, link);
}

// `chmod`, with the mode as a number: `chmod("run.sh", 0x1ed)` is 0755 (Jai has no octal literals; [parse_mode]
// reads "755"). On Windows only the owner's write bit means anything: without it the file is read-only.
chmod :: (path: string, mode: u32) -> error: string {
    return os_chmod(path, mode);
}

// An octal mode such as "755" as a number.
parse_mode :: (octal: string) -> u32, ok: bool {
    value: u32;
    if !octal return 0, false;
    for c: cast([] u8) octal {
        if c < #char "0" || c > #char "7" return 0, false;
        value = value * 8 + (c - #char "0");
    }
    return value, true;
}

// `cp`: copies a file, or a folder with `recursive`. Into `dest` when that's a folder, as `cp` does. Something new gets
// the source's permissions, less the umask, from the moment it exists; a file that was there keeps its own. With
// `recursive`, a link stays a link rather than becoming a copy of what it points to, as `cp -r` does (on Windows that
// needs the same privilege as [ln_s]), and a named pipe becomes a new named pipe rather than something to read.
cp :: (source: string, dest: string, recursive := false) -> error: string {
    info := file_info(source);
    link := recursive && is_link(source);
    if !info.exists && !link return tprint("cp %: no such file or folder", source);
    target := dest;
    if is_dir(dest) target = tprint("%/%", trim_right(dest, "/\\"), shell_basename(source));
    if link return copy_link(source, target);
    if recursive && os_is_fifo(source) return copy_fifo(source, target);
    if info.is_dir {
        if !recursive return tprint("cp %: it's a folder (use recursive)", source);
        if is_inside(target, source) return tprint("cp %: can't copy a folder into itself", source);
        return copy_tree(source, target);
    }
    if !copy_with_mode(source, target) return tprint("cp % %: copy failed", source, target);
    return "";
}

// `mv`: renames, or moves into `dest` when that's a folder. Falls back to copy and delete across file systems.
mv :: (source: string, dest: string) -> error: string {
    if !exists(source) && !is_link(source) return tprint("mv %: no such file or folder", source);
    target := dest;
    if is_dir(dest) target = tprint("%/%", trim_right(dest, "/\\"), shell_basename(source));
    if file_move(source, target) return "";
    // Another file system. A move keeps things as they were, so the umask has no say, and a link or named pipe stays one.
    if is_link(source) || os_is_fifo(source) {
        error := ifx is_link(source) then copy_link(source, target) else copy_fifo(source, target);
        if error return error;
        if !is_link(source) os_chmod_like(source, target);
        if !(file_delete(source) || delete_directory(source)) return tprint("mv %: copied, but couldn't remove the original", source);
        return "";
    }
    if is_dir(source) {
        error := copy_tree(source, target, exact_mode = true);
        if error return error;
        if !delete_directory_tree(source) return tprint("mv %: copied, but couldn't remove the original", source);
        return "";
    }
    if !copy_with_mode(source, target) return tprint("mv % %: failed", source, target);
    os_chmod_like(source, target);
    if !file_delete(source) return tprint("mv %: copied, but couldn't remove the original", source);
    return "";
}

// `rm`, or `rm -r` with `recursive`; with `force`, a missing path is no error. A link is removed, never what it
// points to.
//
// Guarded: it refuses, whatever the flags, an empty path, "." or "..", the root of a file system, the home folder,
// and the current folder or any folder above it. These are compared after resolving the path, so "./x/.." or a link
// to the home folder's parent don't slip through.
rm :: (path: string, recursive := false, force := false) -> error: string {
    guard := rm_guard(path);
    if guard return guard;
    link := is_link(path);
    info := file_info(path);
    if !info.exists && !link return ifx force then "" else tprint("rm %: no such file or folder", path);
    if link || !info.is_dir {
        // Unix asks only that the folder be writable. On Windows a read-only file can't be deleted, so its flag goes first.
        #if OS == .WINDOWS os_make_deletable(path);
        if file_delete(path) return "";
        #if OS == .WINDOWS { if delete_directory(path) return ""; }  // a link to a folder
        return tprint("rm %: can't remove it", path);
    }
    if !recursive return tprint("rm %: it's a folder (use recursive)", path);
    #if OS == .WINDOWS {
        everything := find(path);
        defer free_lines(*everything);
        for everything if !is_link(it) os_make_deletable(it);
    }
    if !delete_directory_tree(path) return tprint("rm -r %: couldn't remove all of it", path);
    return "";
}

Shell_Find :: struct {
    name: string;                    // a glob on the file name, as `-name`; empty matches all
    kind: enum u8 { ANY; FILE; DIR; } = .ANY;
    max_depth := -1;                 // -1: no limit; 0: only the root itself
    min_size := -1;                  // in bytes, files only
    modified_within_seconds := -1.0; // only what changed this recently
}

// `find root ...`: matching paths under `root`, `root` included, sorted; links to folders aren't followed. From
// `context.allocator`; free with [free_lines].
//
// ```jai,no_run
// big := find(".", .{kind = .FILE, name = "*.log", min_size = 1_000_000});
// ```
find :: (root: string, options := Shell_Find.{}) -> [..] string {
    result: [..] string;
    now := current_time_consensus();
    find_walk(root, 0, options, now, *result);
    quick_sort(result, compare_strings);
    return result;
}

Shell_Match :: struct {
    path: string;
    line_number: int;
    line: string;
}

// `grep -r`: lines matching `pattern` in the files, and in folders with `recursive`. The strings are from
// `context.allocator`; free them with [free_matches].
grep_files :: (pattern: string, paths: [] string, recursive := false, regex := false, ignore_case := false, invert := false) -> [..] Shell_Match, error: string {
    result: [..] Shell_Match;
    m, error := make_matcher(.{pattern, regex, ignore_case, invert, false});
    if error return result, error;
    defer free_matcher(*m);
    files: [..] string;
    defer free_lines(*files);
    for paths {
        if is_dir(it) {
            if !recursive return result, tprint("grep %: it's a folder (use recursive)", it);
            found := find(it, .{kind = .FILE});
            array_add(*files, ..found);
            array_free(found);
        } else array_add(*files, copy_string(it));
    }
    for path: files {
        text, ok := read_entire_file(path);
        if !ok continue;
        all := split_lines(text);
        free(text);
        for all if matches(*m, it) array_add(*result, .{copy_string(path), it_index + 1, copy_string(it)});
        free_lines(*all);
    }
    return result, "";
}

free_matches :: (matches: *[..] Shell_Match) {
    for matches.* { free(it.path); free(it.line); }
    array_free(matches.*);
    matches.count = 0; matches.data = null; matches.allocated = 0;
}

// `basename`: the last part of a path, ignoring trailing slashes. A view into `path`.
//
// ```jai
// assert(shell_basename("/usr/lib/") == "lib" && shell_basename("a.txt") == "a.txt" && shell_basename("/") == "/");
// ```
shell_basename :: (path: string) -> string {
    p := path;
    while p.count > 1 && is_separator(p[p.count-1]) p.count -= 1;
    if p.count == 1 && is_separator(p[0]) return p;
    i := p.count;
    while i > 0 && !is_separator(p[i-1]) i -= 1;
    return slice(p, i, p.count - i);
}

// `dirname`: all but the last part, "." when there's none. A view into `path`.
//
// ```jai
// assert(shell_dirname("/usr/lib/") == "/usr" && shell_dirname("a.txt") == "." && shell_dirname("/a") == "/");
// ```
shell_dirname :: (path: string) -> string {
    p := path;
    while p.count > 1 && is_separator(p[p.count-1]) p.count -= 1;
    i := p.count;
    while i > 0 && !is_separator(p[i-1]) i -= 1;
    if i == 0 return ".";
    while i > 1 && is_separator(p[i-1]) i -= 1;
    return slice(p, 0, i);
}

// `realpath`: the absolute path with links resolved, in temporary storage. The path must exist.
realpath :: (path: string) -> string, error: string {
    r, e := os_realpath(path);
    return r, e;
}

// `~` and `~/...` with the home folder, in temporary storage; anything else is returned as it is.
expand_tilde :: (path: string) -> string {
    if path == "~" return os_home();
    if begins_with(path, "~/") || begins_with(path, "~\\") return tprint("%0%", os_home(), slice(path, 1, path.count - 1));
    return path;
}

// The home folder, in temporary storage.
shell_home :: () -> string { return os_home(); }

// `mktemp -d`: a new, empty folder under the system's temporary folder, from `context.allocator`.
make_temp_dir :: (prefix := "jai-shell-") -> string, error: string {
    path, error := os_make_temp_dir(prefix);
    if error return "", error;
    return copy_string(path), "";
}

#scope_module

is_separator :: (c: u8) -> bool {
    #if OS == .WINDOWS return c == #char "/" || c == #char "\\";
    else return c == #char "/";
}

// Whether `path`, which may not exist yet, is `folder` or would be inside it: the nearest part that does exist decides.
is_inside :: (path: string, folder: string) -> bool {
    b, e2 := os_realpath(folder);
    if e2 return false;
    b = trim_right(to_slashes(b), "/");
    rest := "";
    a := path;
    while true {
        real, error := os_realpath(a);
        if !error {
            a = tprint("%0%", trim_right(to_slashes(real), "/"), rest);
            break;
        }
        parent := shell_dirname(a);
        if parent == a return false;
        rest = tprint("/%0%", shell_basename(a), rest);
        a = parent;
    }
    return same_path(a, b) || (a.count > b.count && a[b.count] == #char "/" && same_path(slice(a, 0, b.count), b));
}

// With `exact_mode`, for `mv`, everything gets the source's permissions as they are, with no umask.
copy_tree :: (source: string, dest: string, exact_mode := false) -> error: string {
    error, restore_mode := make_copy_of_dir(source, dest);
    if error return error;
    defer {
        if exact_mode os_chmod_like(source, dest);
        else if restore_mode os_chmod(dest, restore_mode);
    }
    names, ls_error := ls(source, all = true);
    defer free_lines(*names);
    if ls_error return ls_error;
    for names {
        from := tprint("%/%", source, it);
        to := tprint("%/%", dest, it);
        if is_link(from) {
            error = copy_link(from, to);
            if error return error;
        } else if is_dir(from) {
            error = copy_tree(from, to, exact_mode);
            if error return error;
        } else if os_is_fifo(from) {
            error = copy_fifo(from, to);
            if error return error;
            if exact_mode os_chmod_like(from, to);
        } else {
            if !copy_with_mode(from, to) return tprint("cp % %: copy failed", from, to);
            if exact_mode os_chmod_like(from, to);
        }
    }
    return "";
}

// Makes the folder a copy goes into, able to be filled whatever the source's permissions are. Gives what to set when
// it's full, or 0 if that's already right: `cp -r` of a read-only folder, or of a private one, ends up with the same.
make_copy_of_dir :: (from: string, to: string) -> error: string, restore_mode: u32 {
    // Not through a link to a folder elsewhere, whatever's at the other end: `cp -r` refuses that too.
    if is_link(to) return tprint("cp % %: a link is in the way of a folder", from, to), 0;
    if is_dir(to) return "", 0;
    if exists(to) return tprint("cp %: a file is in the way", to), 0;
    error, restore_mode := os_mkdir_for_copy(from, to);
    return error, restore_mode;
}

copy_with_mode :: (from: string, to: string) -> bool {
    #if OS == .WINDOWS return copy_file(from, to);
    else return os_copy_file(from, to);
}

copy_link :: (from: string, to: string) -> error: string {
    target, link := os_read_link(from);
    if !link || !target return tprint("cp %: can't read the link", from);
    // A link's own target is the one thing that mustn't make way: that would leave a link to itself and no file. Another
    // link that happens to lead to the same place is only an older copy, as on a second run. The link itself is refused too.
    from_real, from_error := os_realpath(from);
    to_real, to_error := os_realpath(to);
    if !is_link(to) && !from_error && !to_error && same_path(from_real, to_real) return tprint("cp % %: they're the same file", from, to);
    if same_entry(from, to) return tprint("cp % %: they're the same file", from, to);
    // Whatever other file or link is there makes way, as with `cp -r`. A folder doesn't.
    if (is_link(to) || is_file(to)) && !(file_delete(to) || delete_directory(to)) return tprint("cp % %: can't replace it", from, to);
    return os_symlink(target, to);
}

// Whether two paths name one directory entry, not following a link at the end of either.
same_entry :: (a: string, b: string) -> bool {
    if shell_basename(a) != shell_basename(b) return false;
    real_a, error_a := os_realpath(shell_dirname(a));
    real_b, error_b := os_realpath(shell_dirname(b));
    return !error_a && !error_b && same_path(real_a, real_b);
}

// As with `cp -r`: a new named pipe, in place of any file or link there.
copy_fifo :: (from: string, to: string) -> error: string {
    if same_entry(from, to) return tprint("cp % %: they're the same file", from, to);
    if (is_link(to) || os_is_fifo(to) || is_file(to)) && !file_delete(to) return tprint("cp % %: can't replace it", from, to);
    return os_mkfifo_like(from, to);
}

same_path :: (a: string, b: string) -> bool {
    #if OS == .WINDOWS return equal_nocase(a, b);
    else return a == b;
}

// Why `rm` must refuse `path`, or "".
rm_guard :: (path: string) -> string {
    if !path return "rm: refusing an empty path";
    name := shell_basename(path);
    if name == "." || name == ".." return tprint("rm %: refusing to remove \".\" or \"..\"", path);
    parent, error := os_realpath(shell_dirname(path));
    if error return "";   // nothing there to remove: let rm say so
    parent = trim_right(to_slashes(parent), "/");
    target := ifx name == "/" || (name.count >= 2 && name[name.count-1] == #char "/") then parent else tprint("%/%", parent, name);
    if is_root(path) || is_root(target) || !target return tprint("rm %: refusing to remove the root of a file system", path);
    real_target, target_error := os_realpath(target);
    if !target_error && !is_link(target) target = trim_right(to_slashes(real_target), "/");
    home, home_error := os_realpath(os_home());
    if !home_error && same_path(trim_right(to_slashes(home), "/"), target) return tprint("rm %: refusing to remove the home folder", path);
    cwd, cwd_error := os_realpath(os_cwd());
    if !cwd_error {
        cwd = trim_right(to_slashes(cwd), "/");
        if same_path(cwd, target) return tprint("rm %: refusing to remove the current folder", path);
        prefix := tprint("%/", target);
        if cwd.count > prefix.count && same_path(slice(cwd, 0, prefix.count), prefix) return tprint("rm %: refusing to remove a folder above the current one", path);
    }
    return "";
}

to_slashes :: (s: string) -> string {
    #if OS == .WINDOWS return replace(s, "\\", "/",, temp);
    else return s;
}

is_root :: (path: string) -> bool {
    p := to_slashes(path);
    while p.count > 1 && p[p.count-1] == #char "/" p.count -= 1;
    if p == "/" || p == "" return true;
    #if OS == .WINDOWS {
        if p.count == 2 && p[1] == #char ":" return true;
        if p.count == 3 && p[1] == #char ":" && p[2] == #char "/" return true;
    }
    return false;
}

find_walk :: (path: string, depth: int, options: Shell_Find, now: Apollo_Time, result: *[..] string) {
    info := file_info(path);
    if !info.exists && !is_link(path) return;
    keep := true;
    if options.kind == .FILE && !info.is_file keep = false;
    if options.kind == .DIR && !info.is_dir keep = false;
    if options.name && !glob_match(options.name, shell_basename(path)) keep = false;
    if options.min_size >= 0 && (!info.is_file || info.size < options.min_size) keep = false;
    if options.modified_within_seconds >= 0 && to_float64_seconds(now - info.modified) > options.modified_within_seconds keep = false;
    if keep array_add(result, copy_string(path));
    if !info.is_dir || is_link(path) return;
    if options.max_depth >= 0 && depth >= options.max_depth return;
    names, error := ls(path, all = true);
    defer free_lines(*names);
    base := ifx path.count > 1 then trim_right(path, "/") else path;
    for names find_walk(tprint("%/%", base, it), depth + 1, options, now, result);
}

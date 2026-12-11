"""Checks that nothing in the new build creates, writes, renames or deletes but build_new/owned.jai:

    python3 -I tests/build/writes.py

It reads the build's source, without comments and text. Outside owned.jai and its two files of primitives, every procedure that's called must be the build's own or be on the list
here of what only reads, every C procedure that's declared must be on another, and only some files may start programs. So a standard procedure that isn't listed is found too, whatever it does.
First it tries itself on bad code. It can't see what a program does that the build starts: those are the compiler's own output, downloading, unpacking, tests and examples.
"""
import re, sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent.parent
OWNED = {"build_new/owned.jai", "build_new/owned_posix.jai", "build_new/owned_windows.jai"}

# What the build calls that isn't its own. None of these changes the disk.
STANDARD = set("""
    alloc free print tprint print_to_builder append builder_to_string copy_string to_string temp_c_string array_add array_view array_free NewArray size_of type_of cast no_check xx assert exit
    formatInt formatFloat seconds_since_init sleep_milliseconds get_working_directory set_working_directory get_command_line_arguments
    file_exists read_entire_file visit_files file_modtime_and_size current_time_consensus seconds_to_apollo to_lower_copy memcpy utf8_to_wide wide_to_utf8
    get_build_options set_build_options set_build_options_dc compiler_create_workspace compiler_begin_intercept compiler_end_intercept compiler_wait_for_message compiler_report
    add_build_file add_build_string get_filename
""".split())
C = set("""
    readlink realpath getenv setenv fopen fread fclose gethostname time sysctlbyname gethostuuid
    GetFileAttributesW GetLastError CreateFileW GetFinalPathNameByHandleW CloseHandle GetEnvironmentVariableW SetEnvironmentVariableW GetCurrentProcessId OpenProcess GetExitCodeProcess GetComputerNameA
    RegGetValueA
""".split())
POSIX = {"errno", "ESRCH", "getpid", "kill"}
STARTS_PROGRAMS = {"build_new/archives.jai", "build_new/archive_tool.jai", "build_new/tests.jai", "build_new/programs.jai", "build_new/examples.jai"}
WORDS = {"if", "for", "while", "return", "case", "then", "else", "ifx", "defer", "push_context"}

def code_of(text):
    """Without comments, here-strings, strings and #char."""
    text = re.sub(r"(?ms)#string (\w+)\n.*?^\1$", '""', text)
    return re.sub(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\\n])*"', lambda m: '""' if m[0][0] == '"' else "", text, flags=re.S)

def problems(files):
    """files: {name: text}. The build's own procedures are those declared in any of them."""
    found = []
    code = {name: code_of(text) for name, text in files.items()}
    own = {name: set(re.findall(r"(?m)\b(\w+)\s*::\s*(?:inline\s*)?\(", c)) for name, c in code.items()}
    primitives = {"open_root", "open_in", "kind_in", "close_folder", "make_in", "names_in", "write_new_in", "rename_in", "remove_file_in", "remove_folder_in"}
    everywhere = set().union(*(v for k, v in own.items() if k not in OWNED)) | own.get("build_new/owned.jai", set())
    for name, c in code.items():
        if name in OWNED: continue
        for m in re.finditer(r'(?m)^\s*(\w+)\s*::.*#foreign\s*\w*\s*(?:"([^"]*)")?', re.sub(r"//[^\n]*", "", files[name])):
            if (m[2] or m[1]) not in C: found.append(f"{name}: declares the C procedure {m[2] or m[1]}")
        for m in re.finditer(r"(?<![\w#])((?:\w+\.)*)(\w+)\s*\(", c):
            called, line = m[2], c[:m.start()].count("\n") + 1
            if called in WORDS or called.isdigit(): continue
            if re.match(r"\w+\s*::", c[m.start():]): continue
            if m[1] == "Posix.":
                if called not in POSIX: found.append(f"{name}:{line}: calls Posix.{called}")
            elif called in primitives: found.append(f"{name}:{line}: calls {called}, which is only for owned.jai")
            elif called in ("run_command", "create_process"):
                if name not in STARTS_PROGRAMS or called == "create_process": found.append(f"{name}:{line}: starts a program")
            elif called not in STANDARD and called not in everywhere and called not in declared_foreign(files[name], files) and not is_field(called, code):
                found.append(f"{name}:{line}: calls {called}, which isn't known to change nothing")
        for m in re.finditer(r"#asm\b|#bytes\b|\bsyscall\b", c): found.append(f"{name}: {m[0]}")
        # A procedure can also be passed on without being called by name.
        for word in ("file_delete", "file_move", "file_open", "write_entire_file", "copy_file", "copy_directory", "delete_directory", "delete_directory_tree", "file_link", "make_directory_if_it_does_not_exist", "file_write"):
            if re.search(rf"\b{word}\b", c): found.append(f"{name}: names {word}")
        # fopen only reads here.
        for m in re.finditer(r'c_fopen\([^;]*?,\s*temp_c_string\("([^"]*)"\)', files[name]):
            if m[1] != "r": found.append(f"{name}: opens a file with \"{m[1]}\"")
        if "CreateFileW(" in c and re.search(r"CreateFileW\(\s*\w+\s*,(?!\s*0\s*,)", re.sub(r"CreateFileW\s*::[^\n]*", "", c)): found.append(f"{name}: opens a file for more than its attributes")
    return found

def declared_foreign(text, files):
    return {m[1] for t in files.values() for m in re.finditer(r"(?m)^\s*(\w+)\s*::.*#foreign", t)} if text else set()

def is_field(called, code):
    """A procedure in a struct's member or a local."""
    return any(re.search(rf"(?m)\b{called}\s*:=?\s*\(", c) for c in code.values())

def try_itself(good):
    bad = {
        "file_delete(path);": "file_delete", 'write_entire_file("x", "y");': "write_entire_file", "Posix.unlink(p);": "Posix.unlink", "Posix.rename(a, b);": "Posix.rename", "remove_file_in(*f, name);": "only for owned.jai",
        "make_directory_if_it_does_not_exist(x);": "make_directory", "something_new_in_the_standard_modules(x);": "something_new", 'run_command("rm", x);': "starts a program", "f := file_delete;": "names file_delete",
        'c_fopen(temp_c_string(p), temp_c_string("w"));': 'with "w"', "CreateFileW(w, 0x4000_0000, 0, null, 2, 0, null);": "more than its attributes", "Fs.delete_everything(x);": "delete_everything", "file_delete (path);": "file_delete",
    }
    missed = []
    for line, says in bad.items():
        files = dict(good); files["build_new/results.jai"] += f"\nplanted :: () {{ {line} }}\n"
        if not any(says in p for p in problems(files)): missed.append(line)
    for line, says in {'planted :: (p: *u8) -> s32 #foreign some_libc "unlink";': "unlink", "DeleteFileW :: (p: *u16) -> s32 #foreign kernel32_for_disk;": "DeleteFileW"}.items():
        files = dict(good); files["build_new/disk.jai"] += "\n" + line + "\n"
        if not any(says in p for p in problems(files)): missed.append(line)
    files = dict(good); files["build_new/results.jai"] += '\nplanted :: () { print("file_delete(x)"); }  // file_delete(x)\n'
    if problems(files) != problems(good): missed.append("text and comments aren't code")
    return missed

paths = [REPO / "build_new.jai", *sorted((REPO / "build_new").glob("*.jai")), REPO / "tools" / "sha256.jai"]
files = {str(p.relative_to(REPO).as_posix()): p.read_text() for p in paths}
found = problems(files)
missed = try_itself(files) if not found else []
for p in found: print("FAIL", p)
for m in missed: print("FAIL it doesn't find:", m)
if not OWNED <= files.keys(): sys.exit("FAIL owned.jai and its files aren't all here")
print(f"DONE writes: {len(files)} files, {len(found)} found, {len(missed)} missed")
sys.exit(1 if found or missed else 0)

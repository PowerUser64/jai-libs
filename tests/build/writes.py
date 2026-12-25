"""Checks that nothing in the new build creates, writes, renames or deletes but build_new/owned.jai:

    python3 -I tests/build/writes.py

It reads the build's source, without comments and text. Outside owned.jai and its two files of primitives, every procedure that's called must be the build's own or be on the list
here of what only reads, every C procedure that's declared must be on another, and only some files may start programs. So a standard procedure that isn't listed is found too, whatever it does.
Nor may a procedure that changes the disk be named there, as when it's passed on or given another name. First it tries itself on bad code.

It's against slips, not against someone who wants to get past it. It doesn't see:
  - what the programs do that the build starts, or what they're told to: the compiler's own output, downloading, unpacking, tests, examples, and a command such as `sh -c "rm x"` in a file that may
    start programs;
  - code that's made as text, but that #insert isn't allowed at all, and that only compile.jai may add text to a workspace;
  - whether a path that's read, or given to a program, is the right one.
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
    get_path_of_running_executable faults_in_raw_file declared_name
    get_build_options set_build_options set_build_options_dc compiler_create_workspace compiler_begin_intercept compiler_end_intercept compiler_wait_for_message compiler_report
    add_build_file add_build_string get_filename set_optimization
""".split())
C = set("""
    memmem readlink realpath getenv setenv fopen fread fclose gethostname time sysctlbyname gethostuuid
    GetFileAttributesW GetLastError CreateFileW GetFinalPathNameByHandleW CloseHandle GetEnvironmentVariableW SetEnvironmentVariableW GetCurrentProcessId OpenProcess GetExitCodeProcess GetComputerNameA
    RegGetValueA CreateJobObjectW SetInformationJobObject AssignProcessToJobObject GetCurrentProcess
""".split())
POSIX = {"errno", "ESRCH", "getpid"}
# Only these two files may start or end a process in another way than run_command. SIGNALS is how signals.jai may look at and signal processes, each call word for word: see signals_of.
SIGNALS, SPAWNS, RUNNER = "build_new/signals.jai", "build_new/test_process.jai", {"build_new/test_runner.jai", "build_new/test_threads.jai", "build_new/watch_parent.jai"}
ONLY_IN = {SIGNALS: set("kill getpid getppid getpgid waitid sigaction".split()),
           SPAWNS: {"getrlimit", "setrlimit", "lseek", "read", "waitpid", "_NSGetEnviron", "sigemptyset", "sigaddset", "posix_spawn", "posix_spawnp", *(f"posix_spawn{x}" for x in "_file_actions_init _file_actions_destroy _file_actions_addopen _file_actions_adddup2 attr_init attr_destroy attr_setflags attr_setpgroup attr_setsigmask attr_setsigdefault".split())}}
STARTS_PROGRAMS = {"build_new/archive_tool.jai", SPAWNS, "build_new/start.jai", "build_new/source.jai"}   # run_command in #run can hang for ever on Jacket: see start.jai. source.jai runs a build script with it, which prints as it goes and stops with the build
# What the test runner does with its threads. It's a program of its own.
IN_RUNNER = set("write_string init lock unlock thread_init thread_start thread_is_done get_number_of_processors reset_temporary_storage Thread".split())
WORDS = {"if", "for", "while", "return", "case", "then", "else", "ifx", "defer", "push_context"}

# The test module runs in the tests, not in the build. It may do this more: make the test's own folder, and say in which process it is.
IN_TESTS = {"proc", "write_entire_file", "make_directory_if_it_does_not_exist", "compare_and_swap", "atomic_exchange", "memset", "type_info", "talloc_string", "abs", "array_resize", "type_info_to_string"}
TEST_C = {"prctl", "CreateJobObjectW", "SetInformationJobObject", "AssignProcessToJobObject", "GetCurrentProcess"}

def code_of(text):
    """Without comments, here-strings, strings and #char."""
    text = re.sub(r"(?ms)#string (\w+)\n.*?^\1$", '""', text)
    return re.sub(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\\n])*"', lambda m: '""' if m[0][0] == '"' else "", text, flags=re.S)

def problems(files):
    """files: {name: text}. The build's own procedures are those declared in any of them."""
    found = []
    code = {name: code_of(text) for name, text in files.items()}
    own = {name: set(re.findall(r"(?m)\b(\w+)\s*::\s*(?:inline\s*)?\(", c)) for name, c in code.items()}
    primitives = {"open_root", "open_in", "kind_in", "close_folder", "make_in", "names_in", "new_without_name_in", "write_new_in", "copy_new_in", "link_in", "rename_in", "remove_file_in", "remove_folder_in"}
    everywhere = set().union(*(v for k, v in own.items() if k not in OWNED)) | own.get("build_new/owned.jai", set()) | {"unlock", "close_file_without_name"}   # they only let go of something
    for name, c in code.items():
        if name in OWNED: continue
        in_tests = name.startswith("build_new/testing/")
        allowed, allowed_c = STANDARD | (IN_TESTS if in_tests else set()) | (IN_RUNNER if name in RUNNER else set()), C | (TEST_C if in_tests else set())
        allowed_c = allowed_c | ONLY_IN.get(name, set())
        bare = re.sub(r"//[^\n]*", "", files[name])
        declared = list(re.finditer(r'(\w+)\s*::\s*(?:\([^;{]*?)#foreign\s*\w*\s*(?:"([^"]*)")?', bare))
        for m in declared:
            if (m[2] or m[1]) not in allowed_c: found.append(f"{name}: declares the C procedure {m[2] or m[1]}")
        if len(declared) != len(re.findall(r"#foreign\b", c)): found.append(f"{name}: has a #foreign that this can't read")
        for m in re.finditer(r"(?<![\w#])((?:\w+\.)*)(\w+)\s*\(", c):
            called, line = m[2], c[:m.start()].count("\n") + 1
            if m[1] == "Posix.": continue   # by name, below
            if called in WORDS or called.isdigit(): continue
            if re.match(r"\w+\s*::", c[m.start():]): continue
            if called in primitives: found.append(f"{name}:{line}: calls {called}, which is only for owned.jai")
            elif called in ("run_command", "create_process"):
                if name not in STARTS_PROGRAMS or called == "create_process": found.append(f"{name}:{line}: starts a program")
            elif called not in allowed and called not in everywhere and called not in declared_foreign(files[name], files) and not is_field(called, code):
                found.append(f"{name}:{line}: calls {called}, which isn't known to change nothing")
        for m in re.finditer(r"#asm\b|#bytes\b|\bsyscall\b|#insert\b|#elsewhere\b|#intrinsic\b", c):
            # A variable, and no procedure: what a program that's started gets as its environment.
            if m[0] == "#elsewhere" and name == SPAWNS and c.count("#elsewhere") == 1 and "environ: **u8 #elsewhere libc_for_tests;" in c: continue
            found.append(f"{name}: {m[0]}")
        found += signals_of(name, c, bare)
        for m in re.finditer(r"\bPosix\.(\w+)", c):
            if m[1] not in POSIX: found.append(f"{name}: names Posix.{m[1]}")
        for m in re.finditer(r'(\w+)?\s*(?:::)?\s*#import\s*(?:,\w+\s*)?"(POSIX|System|Windows\w*)"', bare):
            if (name, m[1], m[2]) not in {("build_new/disk.jai", "Posix", "POSIX"), ("build_new/disk.jai", "Wide_Text", "Windows_Utf8"), ("build_new/generator.jai", "Running", "System"), ("build_new/test_runner.jai", "Posix", "POSIX"), ("build_new/test_threads.jai", None, "System")}: found.append(f"{name}: imports {m[2]}")
        if "add_build_string" in c and (name != "build_new/compile.jai" or len(re.findall(r"add_build_string\(", c)) != len(re.findall(r"add_build_string\((?:TEST_SUPPORT|test_main\(program\.tests\)), w\)", c))): found.append(f"{name}: adds text to a program")
        # A procedure can also be passed on without being called by name.
        for word in ("file_delete", "file_move", "file_open", "write_entire_file", "copy_file", "copy_directory", "delete_directory", "delete_directory_tree", "file_link", "make_directory_if_it_does_not_exist", "file_write"):
            if word not in allowed and re.search(rf"\b{word}\b", c): found.append(f"{name}: names {word}")
        # fopen only reads here, and CreateFileW only looks at attributes. Anything but the plain form is found.
        if len(re.findall(r"\bc_fopen\b(?!\s*::)", c)) != len(re.findall(r'c_fopen\((?:temp_c_string\((?:path|"[^"]*")\)), temp_c_string\("r"\)\)', bare)): found.append(f"{name}: opens a file in another way than to read it")
        if len(re.findall(r"\bCreateFileW\b(?!\s*::)", c)) != len(re.findall(r"CreateFileW\(w, 0, ", c)): found.append(f"{name}: opens a file for more than its attributes")
    return found

def signals_of(name, c, bare):
    """A signal is sent in one place. The other call asks with signal 0, which is none. Everything that could send one has to be named here to be found, so C procedures are checked by the list above too."""
    found = []
    sends = r"\b(?:c_)?(?:kill|killpg|tkill|tgkill|raise|sigqueue|pthread_kill|pidfd_send_signal|kill_process|TerminateProcess|TerminateJobObject|GenerateConsoleCtrlEvent)\b"
    if name != SIGNALS:
        found += [f"{name}: names {m[0]}, which ends processes: only {SIGNALS} may" for m in re.finditer(sends, c)]
        if "send_kill" in c: found.append(f"{name}: names send_kill, which is only for {SIGNALS}")
        return found
    if len(re.findall(r"\bc_sigaction\b(?!\s*::)", c)) != c.count("c_sigaction(CHILD_ENDED, null, now.data)"): found.append(f"{name}: does more with sigaction than to ask")
    left = c
    for whole, count in (('c_kill    :: (target: s32, signal: s32) -> s32 #foreign libc_for_signals ""', 1), ("if c_kill(cast(s32) id, 0) == 0 return true;", 1), ("send_kill :: (target: s32) { c_kill(target, 9); }", 1),
                         ("        target, why_not := signal_target(what, own_ids());\n        if why_not.count return why_not;\n        send_kill(cast(s32) target);\n", 1)):
        if left.count(whole) != count: found.append(f"{name}: should have this {count} times: {whole.strip()}")
        left = left.replace(whole, "")
    if re.search(sends + r"|\bsend_kill\b", left): found.append(f"{name}: sends a signal in another way than the one that's been looked at")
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
        'c_fopen(temp_c_string(p), temp_c_string("w"));': "in another way", 'c_fopen(temp_c_string(p), temp_c_string("r+"));': "in another way", "c_fopen(temp_c_string(p), temp_c_string(MODE));": "in another way", 'c_fopen(temp_c_string("a;b"), temp_c_string("w"));': "in another way",
        "CreateFileW(wide(p), 0x4000_0000, 0, null, 2, 0, null);": "more than its attributes", '#insert "file_delete(p);";': "#insert", "trimmed := Posix.unlink; trimmed(p);": "Posix.unlink", 'P2 :: #import "POSIX"; P2.unlink(p);': "imports POSIX",
        'add_build_string("main :: () {}", w);': "adds text", "file_delete\n(p);": "file_delete", "CreateFileW(w, 0x4000_0000, 0, null, 2, 0, null);": "more than its attributes", "Fs.delete_everything(x);": "delete_everything", "file_delete (path);": "file_delete",
    }
    missed = []
    for line, says in bad.items():
        files = dict(good); files["build_new/results.jai"] += f"\nplanted :: () {{ {line} }}\n"
        if not any(says in p for p in problems(files)): missed.append(line)
    for line, says in {'planted :: (p: *u8) -> s32 #foreign some_libc "unlink";': "unlink", "DeleteFileW :: (p: *u16) -> s32 #foreign kernel32_for_disk;": "DeleteFileW",
                       'planted :: (p: *u8) -> s32\n    #foreign some_libc "unlink";': "unlink", 'a :: (p: *u8) -> *u8 #foreign x "getenv"; b :: (p: *u8) -> s32 #foreign x "unlink";': "unlink", "unlink :: (p: *u8) -> s32 #elsewhere some_libc;": "#elsewhere"}.items():
        files = dict(good); files["build_new/disk.jai"] += "\n" + line + "\n"
        if not any(says in p for p in problems(files)): missed.append(line)
    for line, says in {"Posix.kill(-1, 9);": "kill", "kill_process(*p);": "kill_process", "c_kill(-1, 9);": "c_kill", "send_kill(-1);": "send_kill", "x := send_kill; x(-1);": "send_kill", "raise(9);": "raise"}.items():
        for place in ("build_new/tests.jai", SPAWNS, "build_new/lock.jai"):
            files = dict(good); files[place] += f"\nplanted :: () {{ {line} }}\n"
            if not any(says in p for p in problems(files)): missed.append(f"{line} in {place}")
    for line in ('stop :: (p: s32, s: s32) -> s32 #foreign libc_for_disk "kill";', 'stop :: (p: s32, s: s32) -> s32 #foreign libc_for_disk "killpg";', 'stop :: (p: *void, s: u32) -> s32 #foreign kernel32_for_disk "TerminateProcess";'):
        files = dict(good); files["build_new/disk.jai"] += "\n" + line + "\n"
        if not any("declares the C procedure" in p for p in problems(files)): missed.append(line)
    for a, b in (("c_sigaction(CHILD_ENDED, null, now.data)", "c_sigaction(CHILD_ENDED, now.data, null)"), ("c_kill(target, 9);", "c_kill(-1, 9);"), ("c_kill(cast(s32) id, 0)", "c_kill(cast(s32) id, 15)"), ("        if why_not.count return why_not;\n        send_kill", "        send_kill"), ("\n#scope_file\n", "\nplanted :: () { send_kill(-1); }\n#scope_file\n")):
        files = dict(good)
        if a not in files[SIGNALS]: missed.append(f"{a} isn't in {SIGNALS}"); continue
        files[SIGNALS] = files[SIGNALS].replace(a, b, 1)
        if not any(p.startswith(SIGNALS) for p in problems(files)): missed.append(f"{b} in {SIGNALS}")
    files = dict(good); files["build_new/results.jai"] += '\nplanted :: () { print("file_delete(x)"); }  // file_delete(x)\n'
    if problems(files) != problems(good): missed.append("text and comments aren't code")
    return missed

paths = [REPO / "build_new.jai", *sorted((REPO / "build_new").rglob("*.jai")), REPO / "tools" / "sha256.jai"]
files = {str(p.relative_to(REPO).as_posix()): p.read_text() for p in paths}
found = problems(files)
missed = try_itself(files) if not found else []
for p in found: print("FAIL", p)
for m in missed: print("FAIL it doesn't find:", m)
if not OWNED <= files.keys(): sys.exit("FAIL owned.jai and its files aren't all here")
print(f"DONE writes: {len(files)} files, {len(found)} found, {len(missed)} missed")
sys.exit(1 if found or missed else 0)

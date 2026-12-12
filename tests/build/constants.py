"""Compares the systems' constants in build_new/ with the headers of the machine that this runs on, by a small C program. Linux and macOS.

    python3 -I tests/build/constants.py <a new or empty folder>

Jai has no headers, so the numbers are written out in the source, and were typed from memory for macOS. A wrong one fails in ways that tell little, such as a lock that isn't one. Each value is read from the
source: the text in TABLE has to be there, so a constant that's changed or moved makes this fail too.
"""
import os, re, subprocess, sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent.parent
MACOS, ARM = sys.platform == "darwin", os.uname().machine in ("arm64", "aarch64")
if not MACOS and sys.platform != "linux": sys.exit("for Linux and macOS only")

def here(macos, linux, linux_arm=None): return macos if MACOS else (linux_arm if ARM and linux_arm else linux)

O, S, T, D, P = "owned_posix.jai", "signals.jai", "test_process.jai", "disk.jai", "testing/jai_libs_testing/process.jai"
# (what C calls it, the file, the text in it on this system, with the value as its last number)
TABLE = [
    ("ENOENT", O, "NO_ENTRY          :: 2"), ("EEXIST", O, "THERE_ALREADY     :: 17"), ("ENOTDIR", O, "NOT_A_FOLDER      :: 20"), ("EINVAL", O, "NOT_A_LINK_AT_ALL :: 22"),
    ("ELOOP", O, here("A_LINK       :: 62", "A_LINK       :: 40")), ("EWOULDBLOCK", O, here("WOULD_BLOCK  :: 35", "WOULD_BLOCK  :: 11")),
    ("O_NONBLOCK", O, here("O_NONBLOCK   :: 4", "O_NONBLOCK   :: 0x800")),
    ("O_DIRECTORY", O, here("O_DIRECTORY  :: 0x10_0000", "O_DIRECTORY :: 0x1_0000", "O_DIRECTORY :: 0x4000")),
    ("O_NOFOLLOW", O, here("O_NOFOLLOW   :: 0x100", "O_NOFOLLOW :: 0x2_0000", "O_NOFOLLOW :: 0x8000")),
    ("O_CLOEXEC", O, here("O_CLOEXEC    :: 0x100_0000", "O_CLOEXEC    :: 0x8_0000")),
    ("AT_REMOVEDIR", O, here("AT_REMOVEDIR :: 0x80", "AT_REMOVEDIR :: 0x200")),
    ("offsetof(struct dirent, d_name)", O, here("NAME_IN_ENTRY :: 21", "NAME_IN_ENTRY :: 19")),
    ("P_PID", S, "ONE_PROCESS :: 1"), ("SIGCHLD", S, here("CHILD_ENDED :: 20", "CHILD_ENDED :: 17")), ("SA_NOCLDWAIT", S, here("NO_ENDED_CHILDREN :: 0x20", "NO_ENDED_CHILDREN :: 2")), ("offsetof(struct sigaction, sa_flags) / 4", S, here("FLAGS_AT :: 3", "FLAGS_AT :: 34")),
    ("offsetof(struct sigaction, sa_handler)", S, None), ("WNOHANG", S, "WITHOUT_WAITING :: 1"), ("WEXITED", S, "THAT_ENDED :: 4"), ("EINTR", S, "INTERRUPTED :: 4"), ("EINTR", T, "INTERRUPTED :: 4"),
    ("WNOWAIT", S, here("LEAVE_IT :: 0x20", "LEAVE_IT :: 0x0100_0000")), ("offsetof(siginfo_t, si_pid) / 4", S, here("WHOSE :: 3", "WHOSE :: 4")),
    ("O_WRONLY", T, "WRITE_ONLY :: 1"), ("O_APPEND", T, here("AT_THE_END :: 8", "AT_THE_END :: 0x400")),
    ("POSIX_SPAWN_SETPGROUP", T, "NEW_GROUP :: 2"), ("POSIX_SPAWN_SETSIGDEF", T, "USUAL_SIGNALS :: 4"), ("POSIX_SPAWN_SETSIGMASK", T, "SIGNAL_MASK :: 8"), ("SIGPIPE", T, "BROKEN_PIPE :: 13"),
    ("LOCK_EX", O, "EXCLUSIVE :: 2"), ("LOCK_NB", O, "AT_ONCE   :: 4"), ("ENOENT", D, "NO_ENTRY :: 2"), ("ENOTDIR", D, "NOT_A_FOLDER :: 20"), ("EINVAL", D, "INVALID :: 22"),
]
if MACOS: TABLE += [("AT_FDCWD", O, "AT_FDCWD     :: -2"), ("AT_SYMLINK_NOFOLLOW", O, "NO_FOLLOWING :: 0x20"), ("POSIX_SPAWN_CLOEXEC_DEFAULT", T, "NOTHING_ELSE_OPEN :: 0x4000")]
else: TABLE += [("AT_FDCWD", O, "AT_FDCWD     :: -100"), ("O_PATH", O, "O_PATH       :: 0x20_0000"), ("O_RDWR", O, "O_RDWR       :: 2"), ("O_CREAT", O, "O_CREAT      :: 0x40"), ("O_EXCL", O, "O_EXCL       :: 0x80"), ("RLIMIT_CORE", T, "CORE :: 4"), ("PR_SET_PDEATHSIG", P, "WHEN_THE_PARENT_ENDS :: 1")]
# How much room the Jai code gives what C fills: (what C calls it, the file, the text, the bytes that the text means)
ROOM = [("sizeof(posix_spawn_file_actions_t)", T, "actions, attributes: [64] u64", 512), ("sizeof(posix_spawnattr_t)", T, "actions, attributes: [64] u64", 512), ("sizeof(sigset_t)", T, "signals: [16] u64", 128), ("sizeof(struct sigaction)", S, "now: [64] u32", 256), ("sizeof(siginfo_t)", S, "information: [64] s32", 256)]

def number(text): return int(re.search(r"(-?(?:0x[0-9a-fA-F_]+|[0-9_]+))$", text)[1].replace("_", ""), 0)

def main():
    folder = Path(sys.argv[1]); folder.mkdir(parents=True, exist_ok=True)
    names = list(dict.fromkeys([t[0] for t in TABLE] + [r[0] for r in ROOM]))
    lines = "\n".join(f'    printf("%lld\\n", (long long) ({n}));' for n in names)
    (folder / "constants.c").write_text(("" if MACOS else "#define _GNU_SOURCE\n") + "#include <dirent.h>\n#include <errno.h>\n#include <fcntl.h>\n#include <signal.h>\n#include <spawn.h>\n#include <stddef.h>\n#include <stdio.h>\n"
                                        "#include <sys/file.h>\n#include <sys/resource.h>\n#include <sys/wait.h>\n#include <unistd.h>\n" + ("" if MACOS else "#include <sys/prctl.h>\n") + "int main(void) {\n" + lines + "\n    return 0;\n}\n")
    subprocess.run(["cc", "-o", str(folder / "constants"), str(folder / "constants.c")], check=True)
    real = dict(zip(names, map(int, subprocess.run([str(folder / "constants")], check=True, capture_output=True, text=True).stdout.split())))
    wrong = 0
    def check(ok, what):
        nonlocal wrong
        if not ok: wrong += 1; print("FAIL", what)
    for name, file, text in TABLE:
        if text is None: check(real[name] == 0, f"{name} is {real[name]} here, and {file} reads it at the beginning"); continue
        source = (REPO / "build_new" / file).read_text()
        check(text + ";" in source, f"{file} has no `{text};`, so there's nothing to compare {name} with")
        check(number(text) == real[name], f"{name} is {real[name]} ({real[name]:#x}) here, and {file} says {text}")
    for name, file, text, room in ROOM:
        check(text in (REPO / "build_new" / file).read_text(), f"{file} has no `{text}`, so there's no telling whether {name} fits")
        check(real[name] <= room, f"{name} is {real[name]} bytes here, and {file} has room for {room}")
    print(f"DONE constants: {len(TABLE) + len(ROOM)} on {sys.platform} {os.uname().machine}, {wrong} wrong")
    return 1 if wrong else 0

sys.exit(main())

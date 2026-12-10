#!/usr/bin/env python3
# Runs a program on a terminal of its own, for tests/processes.jai: a real controlling terminal, a real Ctrl-C.
#     in_terminal.py <text to type after READY, with \x03 as Ctrl-C> <seconds allowed> <program> <arguments...>
# Prints what the program wrote, then "status: exit N", "status: signal N" or "status: hung".
import os, pty, select, signal, sys, time

typed = sys.argv[1].encode().decode("unicode_escape").encode("latin-1")
allowed = float(sys.argv[2])
for s in (signal.SIGINT, signal.SIGQUIT, signal.SIGHUP, signal.SIGTERM):
    signal.signal(s, signal.SIG_DFL)
signal.pthread_sigmask(signal.SIG_SETMASK, [])
pid, master = pty.fork()
if pid == 0:
    os.execv(sys.argv[3], sys.argv[3:])
output = b""
sent = False
began = time.time()
status = None
while time.time() - began < allowed:
    ready, _, _ = select.select([master], [], [], 0.05)
    if ready:
        try:
            data = os.read(master, 65536)
        except OSError:
            data = b""
        output += data
    if not sent and b"READY" in output:
        sent = True
        time.sleep(0.3)
        if typed:
            os.write(master, typed)
    done, code = os.waitpid(pid, os.WNOHANG)
    if done:
        status = code
        break
# What it wrote just before it ended.
while status is not None:
    try:
        data = os.read(master, 65536)
    except OSError:
        break
    if not data:
        break
    output += data
os.write(1, output.replace(b"\r\n", b"\n"))
if status is None:
    print("status: hung")
    os.killpg(pid, signal.SIGKILL)
elif os.WIFSIGNALED(status):
    print("status: signal", os.WTERMSIG(status))
else:
    print("status: exit", os.WEXITSTATUS(status))

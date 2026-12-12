# Runs a command and writes its peak memory (its own and its children's, the larger) in KB to a file: python3 rss.py <file> <command...>
import resource, subprocess, sys
code = subprocess.call(sys.argv[2:])
open(sys.argv[1], "w").write(f"{resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss}\n")
sys.exit(code)

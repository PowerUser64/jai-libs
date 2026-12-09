# Temporary diagnostics. Run in llama.cpp's build folder (b/) with the GCC 11 build done. Names the source file, then the
# optimization, whose code under GCC 11 turns armv8.6_1's output into garbage; and tests -ffp-contract=off on the embedding.
import json, os, re, shlex, shutil, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
model, golden, embed_diff = sys.argv[1:4]
PROMPT = "Once upon a time, there was a little girl named Lily."
root = os.getcwd()
commands = json.load(open('compile_commands.json'))
def entries(variant):
    tag = f'ggml-cpu-{variant}.dir/'
    return [e for e in commands if tag in e['command'] and 'feats' not in e['file']]
def short(e): return e['file'].split('/src/')[-1]
def compile_one(e, swap=None, extra=()):
    args = shlex.split(e['command'])
    if swap: args[0] = swap[0] if args[0].endswith(('gcc-11', 'cc')) else swap[1]
    args[1:1] = list(extra)
    r = subprocess.run(args, cwd=e['directory'], capture_output=True, text=True)
    if r.returncode: print('compile failed', short(e), r.stderr[-400:])
def link(variant):
    d = 'ggml/src'
    cmd = open(f'{d}/CMakeFiles/ggml-cpu-{variant}.dir/link.txt').read()
    subprocess.run(cmd, shell=True, cwd=d, check=True, capture_output=True)
def alone(variant):
    for f in os.listdir('bin'):
        if f.startswith('libggml-cpu-') and f != f'libggml-cpu-{variant}.so': os.rename(f'bin/{f}', f'hold-{f}')
def restore():
    for f in os.listdir('.'):
        if f.startswith('hold-'): os.rename(f, f'bin/{f[5:]}')
def generates():
    r = subprocess.run(['bin/simple_ids', '-m', model, '-n', '16', PROMPT], capture_output=True, text=True, errors='replace')
    return 'She loved to play' in r.stdout
def embedding():
    r = subprocess.run(['bin/embed_oracle', model, 'The cat sat on the mat.'], capture_output=True, text=True)
    d = subprocess.run([sys.executable, '-I', embed_diff, golden], input=r.stdout, capture_output=True, text=True)
    return d.stdout.strip()
def rebuild_all(variant, extra):
    with ThreadPoolExecutor(4) as p: list(p.map(lambda e: compile_one(e, extra=extra), entries(variant)))
    link(variant)

V = 'armv8.6_1'
alone(V)
print('baseline GCC 11, right text:', generates(), flush=True)
e = [x for x in entries(V) if x['file'].endswith('arch/arm/repack.cpp')][0]
args = shlex.split(e['command'])
obj = os.path.join(e['directory'], args[args.index('-o') + 1])
shutil.copy(obj, 'o11.o')
compile_one(e, swap=('gcc-12', 'g++-12')); shutil.copy(obj, 'o12.o')
names = [l.split()[2] for l in subprocess.run(['nm', '--defined-only', '-g', 'o11.o'], capture_output=True, text=True).stdout.splitlines() if l.split()[1] == 'T']
print(len(names), 'global functions in the GCC 11 object', flush=True)
d = 'ggml/src'
base = open(f'{d}/CMakeFiles/ggml-cpu-{V}.dir/link.txt').read()
m = re.search(r'-o \S+', base)
extra = os.path.abspath('one.o')
cmd = base[:m.end()] + ' ' + extra + base[m.end():]
culprits = []
for n in names:
    subprocess.run(['objcopy', f'--weaken-symbol={n}', 'o11.o', obj], check=True)
    subprocess.run(['objcopy', f'--keep-global-symbol={n}', 'o12.o', extra], check=True)
    subprocess.run(cmd, shell=True, cwd=d, check=True, capture_output=True)
    good = generates()
    if good: culprits.append(n); print(f'{n}: GCC 12 alone makes it RIGHT', flush=True)
print('functions that fix it alone:', culprits, flush=True)
for n in culprits:
    for f in ['o11.o', 'o12.o']:
        print(f'##### {n} from {f}', flush=True)
        r = subprocess.run(['objdump', '-dr', '--no-show-raw-insn', f'--disassemble={n}', f], capture_output=True, text=True).stdout
        print('\n'.join(l for l in r.splitlines() if l.startswith((' ', '\t')))[:9000], flush=True)
shutil.copy('o11.o', obj); link(V)
restore()

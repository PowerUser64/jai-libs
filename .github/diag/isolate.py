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
flipped = []
for e in entries(V):
    compile_one(e, swap=('gcc-12', 'g++-12')); link(V)
    good = generates()
    print(f'{short(e):45} from GCC 12 alone: {"RIGHT" if good else "garbage"}', flush=True)
    if good: flipped.append(e)
    compile_one(e); link(V)
print('files that fix it:', [short(e) for e in flipped], flush=True)
FLAGS = ['-O2', '-O1', '-fno-tree-vectorize', '-fno-tree-slp-vectorize', '-fno-tree-loop-vectorize', '-fno-vect-cost-model',
         '-msve-vector-bits=128', '-fno-strict-aliasing', '-march=armv8.6-a+dotprod+fp16+i8mm+nosve']
for e in flipped:
    for f in FLAGS:
        # Later options win, so these go at the end of the options by way of the compile command's own order.
        args = shlex.split(e['command']); i = args.index('-o'); args[i:i] = [f]
        r = subprocess.run(args, cwd=e['directory'], capture_output=True, text=True)
        if r.returncode: print(short(e), f, 'compile failed', r.stderr[-200:]); continue
        link(V); print(f'{short(e):35} GCC 11 {f:45}: {"RIGHT" if generates() else "garbage"}', flush=True)
    compile_one(e); link(V)
restore()
for v in ['armv8.0_1', 'armv8.2_1']:
    alone(v)
    print(f'{v} GCC 11 as built:          {embedding()}', flush=True)
    rebuild_all(v, ['-ffp-contract=off'])
    print(f'{v} GCC 11 -ffp-contract=off: {embedding()}', flush=True)
    restore()

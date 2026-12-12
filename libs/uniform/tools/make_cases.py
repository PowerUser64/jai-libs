#!/usr/bin/env python3
"""For maintainers: writes tests/data/cases.txt, what RE2 answers for a pattern and a text. The tests don't need this or RE2.

    uv venv v && uv pip install -p v/bin/python google-re2==1.1.20261208
    v/bin/python tools/make_cases.py path/to/re2 > tests/data/cases.txt

path/to/re2 is a clone of github.com/google/re2, for the patterns of its re2/testing/search_test.cc (BSD-3-Clause, licenses/RE2-LICENSE).
The other patterns are random, from a fixed seed: well-formed ones, junk, of which RE2 refuses most, and small ones about groups. A line is a pattern, a text and the
answer, separated by tabs: E for a pattern that's refused, - for no match, or the start and end of the match and of each group, or x for a
group that took no part. A byte that isn't printable ASCII, and ~, is ~ and two hexadecimal digits.
"""
import random
import re
import sys

import re2

R = random.Random(20261211)
ATOMS = ['a', 'b', 'c', 'ab', '.', '^', '$', r'\b', r'\B', r'\A', r'\z', '[ab]', '[^a]', '[a-c]', r'\d', r'\w', r'\s', r'\D', r'\W', r'\S', 'x', 'A', 'é', 'β', 'k', 's',
         r'\n', '\n', r'[^\n]', r'\x61', r'\x{3b2}', r'\pL', r'\p{Lu}', r'\P{Ll}', r'\p{Greek}', '[[:alpha:]]', '[[:^digit:]]', r'[^\w]', '[é-ω]', r'[\x{80}-\x{7ff}]',
         r'[\x{800}-\x{ffff}]', '[^é]', r'\.', '-', r'[a\-z]', '[]a]', r'\C', '(?:)', '()', 'aaa', '{', '1', ' ', '[日-本]', '😀', r'\Qa.b\E', r'\Q+\E', r'\141', '[ -~]']
TEXT = ['a', 'a', 'b', 'c', 'A', 'B', 'x', '\n', ' ', '1', '_', 'é', 'É', 'β', 'Β', 'k', 'K', '\u212a', 's', 'ſ', '.', '-', '日', '本', '😀', '+', '{', 'Ω', 'ß', 'ẞ']
JUNK = list('ab()[]{}|*+?^$.\\-,:=<>!PpQEdwsbxiU0129 éβ') + ['(?', '(?:', '[^', '[[:', r'\p{', r'\x{', '{1,', r'\Q', r'\E', '(?P<', '(?<', '[:alpha:]', r'\pN', 'Greek}', '{1000}', '(?i)']


def pattern(depth):
    k = R.random()
    if depth <= 0 or k < .3: return R.choice(ATOMS)
    if k < .55: return ''.join(pattern(depth - 1) for _ in range(R.randint(2, 4)))
    if k < .65: return '(?:' + '|'.join(pattern(depth - 1) for _ in range(R.randint(2, 4))) + ')'
    if k < .72: return '(' + '|'.join(pattern(depth - 1) if R.random() < .85 else '' for _ in range(R.randint(1, 3))) + ')'
    if k < .76: return R.choice(['(?i:', '(?s:', '(?m:', '(?U:', '(?ims:', '(?-i:', '(?P<n1>', '(?<m2>']) + pattern(depth - 1) + ')'
    repeat = R.choice(['*', '+', '?', '*?', '+?', '??', '{2}', '{0}', '{1,3}', '{2,}', '{0,1}', '{1,2}?', '{0,}?', '{,2}', '{3'])
    p = pattern(depth - 1)
    return (p if R.random() < .4 else '(?:' + p + ')' if R.random() < .5 else '(' + p + ')') + repeat


def small(depth):
    """Groups within repetitions of what can be empty, where the order in which ways are tried shows in the groups and nowhere else."""
    if depth == 0: return R.choice(['a', 'b', '', '^', '$', '(a)', '(b)', 'a|b', '.', r'\b', '(a|b)', '(a|ab)', '()', '(b|)', '(|a)', r'\B'])
    k = R.randint(0, 5)
    if k == 0: return '(' + small(depth - 1) + '|' + small(depth - 1) + ')'
    if k < 3: return small(depth - 1) + small(depth - 1)
    if k < 5: return ('(?:' if k == 3 else '(') + small(depth - 1) + ')' + R.choice(['*', '+', '?', '*?', '+?', '??'])
    return '(?:' + small(depth - 1) + '|' + small(depth - 1) + ')'


def text():
    b = bytearray(''.join(R.choice(TEXT) for _ in range(R.choice([0, 1, 2, 3, 5, 8, 13]))).encode())
    if R.random() < .1: b.insert(R.randint(0, len(b)), R.choice([0x80, 0xFF, 0xC3, 0xE2, 0xF0, 0, 0xC0, 0xED]))
    return bytes(b)


def c_string(s):
    """What C reads in one or more adjacent string literals."""
    names = {'n': 10, 't': 9, 'r': 13}
    def one(m):
        e = m[0][1:]
        if e[0] == 'x': return chr(int(e[1:], 16))
        if e[0] in '01234567': return chr(int(e, 8))
        return chr(names.get(e, ord(e)))
    literals = re.findall(r'"((?:[^"\\]|\\.)*)"', s, re.S)
    return ''.join(re.sub(r'\\(x[0-9a-fA-F]+|[0-7]{1,3}|.)', one, x.encode().decode('latin1')) for x in literals).encode('latin1')


def upstream(folder):
    source = open(folder + '/re2/testing/search_test.cc', encoding='utf-8').read()
    table = source[source.index('simple_tests[] = {'):]
    string = r'((?:"(?:[^"\\]|\\.)*"\s*)+)'
    return [(c_string(m[1]), c_string(m[2])) for m in re.finditer(r'\{\s*' + string + r',\s*' + string + r'\}', table[:table.index('\n};')])]


def answer(p, t, options):
    try:
        compiled = re2.compile(p, options)
    except re2.error:
        return 'E'
    m = compiled.search(t)
    if not m: return '-'
    return ' '.join('x' if m.start(i) < 0 else '%d,%d' % m.span(i) for i in range(compiled.groups + 1))


def show(b):
    return ''.join(chr(c) if 0x20 <= c < 0x7F and c != 0x7E else '~%02X' % c for c in b)


options = re2.Options()
options.log_errors = False
options.max_mem = 64 << 20
cases = upstream(sys.argv[1])
assert len(cases) == 237, len(cases)
for _ in range(3500): cases.append((pattern(R.randint(1, 4)).encode(), text()))
for _ in range(2000):
    p = ''.join(R.choice(JUNK) for _ in range(R.randint(1, 12)))
    # Two differences that are meant: a smaller limit on the program, and ASCII names of groups.
    if re.search(r'\\p.*\{1000', p, re.I) or re.search(r'\(\?P?<\w*[^\x00-\x7f]', p): continue
    cases.append((p.encode(), text()))
for _ in range(2500):
    p = R.choice(['', '', '^', r'\A']) + small(R.randint(1, 4)) + R.choice(['', '', '$', r'\z'])
    cases.append((p.encode(), R.choice([b'', b'a', b'ab', b'aab', b'ba', b'abab'])))
for p, t in cases: print(show(p), show(t), answer(p, t, options), sep='\t')

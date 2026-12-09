# Temporary diagnostics: largest difference of an embedding (one value a line on stdin) from the x64 golden values.
import re, sys
text = open(sys.argv[1]).read()
golden = [float(x) for x in re.findall(r'-?\d+\.\d+(?:e-?\d+)?', text[text.index('EMBEDDING :: float64'):])]
got = [float(x) for x in sys.stdin.read().split()]
print('  embedding: %d values (golden %d), worst difference from x64 golden %.6f' % (len(got), len(golden), max(abs(a - b) for a, b in zip(got, golden))))

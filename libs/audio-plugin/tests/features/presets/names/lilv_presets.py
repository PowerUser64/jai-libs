# Reads Names.lv2's presets with lilv, as an LV2 host does, and checks them against the presets written in names.jai:
# nine presets with nine URIs (so "A B" and "A%20B" are two), each one's label, and each value read back as the same
# 32-bit float as the field in names.jai holds. The floats come from Python's struct, not from audio-plugin.
#
#   LV2_PATH=<folder holding Names.lv2> python3 lilv_presets.py
#
# Uses the system's lilv Python module (python3-lilv); set LILV_PY to a folder holding another lilv.py to use that.
import os, struct, sys
if os.environ.get("LILV_PY"): sys.path.insert(0, os.environ["LILV_PY"])
import lilv

def f32(x): return struct.unpack("<f", struct.pack("<f", x))[0]

URI = "urn:jai-libs:audio-plugin:org.jai-libs.audio-plugin.names"
DEFAULTS = {"tiny": 0.5, "small": 0.00012345678, "cutoff": 1000, "mode": 0, "big": 0}
PRESETS = {
    "A B": {"tiny": 0.1},
    "A%20B": {"tiny": 0.2},
    "Café ✓": {"tiny": 0.00012345678, "small": 0.000121967656},
    'Quote "x"': {"tiny": 0.000003141, "small": 0.00000012345678},
    "Back\\slash": {"cutoff": 20, "small": 0.33333334},
    "Hash#tag": {"cutoff": 20000, "mode": 2, "tiny": 0.104274996},
    "Tab\there": {"big": -99999, "tiny": 0.00000098765432, "cutoff": 15903.7705},
    "New\nline": {"mode": 1, "cutoff": 123.456},
    "a/b": {"cutoff": 19999.998, "tiny": 0.99999994},
}
# Each port's default, minimum and maximum, as floats, which is how lilv reads them.
RANGES = {"tiny": (0.5, 0, 1), "small": (0.00012345678, 0.00000012345678, 0.5), "cutoff": (1000, 20, 20000), "mode": (0, 0, 2), "big": (0, -100000, 100000)}
RANGES = {k: tuple(f32(x) for x in v) for k, v in RANGES.items()}

failures = []
def check(ok, what):
    if not ok: failures.append(what)

world = lilv.World()
world.load_all()
pset = lilv.Namespace(world, "http://lv2plug.in/ns/ext/presets#")
lv2 = lilv.Namespace(world, "http://lv2plug.in/ns/lv2core#")
rdfs = lilv.Namespace(world, "http://www.w3.org/2000/01/rdf-schema#")
plugin = world.get_all_plugins().get_by_uri(world.new_uri(URI))
if plugin is None: sys.exit(f"lilv finds no {URI}: is LV2_PATH right?")

for i in range(plugin.get_num_ports()):
    port = plugin.get_port_by_index(i)
    symbol = str(port.get_symbol())
    if symbol not in RANGES: continue
    default, minimum, maximum = port.get_range()
    got = (float(default), float(minimum), float(maximum))
    check(got == RANGES[symbol], f"port {symbol}: default, minimum, maximum {got}, want {RANGES[symbol]}")

seen = {}
for preset in plugin.get_related(pset.Preset):
    uri = str(preset)
    world.load_resource(preset)
    labels = [str(n) for n in world.find_nodes(preset, rdfs.label, None)]
    values = {}
    for port in world.find_nodes(preset, lv2.port, None):
        values[str(world.get(port, lv2.symbol, None))] = float(world.get(port, pset.value, None))
    check(len(labels) == 1, f"{uri}: labels {labels}")
    if labels: seen[labels[0]] = (uri, values)

check(len(seen) == len(PRESETS), f"lilv sees {len(seen)} presets with labels, want {len(PRESETS)}: {sorted(seen)}")
check(len({uri for uri, _ in seen.values()}) == len(seen), "two presets have one URI")
for name, sets in PRESETS.items():
    if name not in seen:
        failures.append(f"no preset {name!r}")
        continue
    uri, values = seen[name]
    want = {k: f32(sets.get(k, v)) for k, v in DEFAULTS.items()}
    check(values == want, f"{name!r} ({uri}): {values}, want {want}")

for f in failures: print("FAIL:", f)
print(f"{len(seen)} presets read with lilv; {len(failures)} failures")
sys.exit(1 if failures else 0)

# Reads Names.lv2's presets with lilv, as an LV2 host does, and checks them against the presets written in names.jai:
# nine presets with nine URIs (so "A B" and "A%20B" are two), each one's label, and each value read back as the same
# 32-bit float as the field in names.jai holds. The floats come from Python's struct, not from audio-plugin.
#
#   LV2_PATH=<folder holding Names.lv2> python3 lilv_presets.py
#
# Calls lilv's C library (liblilv-0.so.0, from lilv-utils) through ctypes, as Ubuntu 22.04 has no python3-lilv.
import ctypes, struct, sys

def f32(x): return struct.unpack("<f", struct.pack("<f", x))[0]

URI = "urn:jai-libs:audio-plugin:org.jai-libs.audio-plugin.names"
DEFAULTS = {"tiny": 0.5, "small": 0.00012345678, "cutoff": 1000, "mode": 0, "big": 0, "third": 0.33333334, "low_end": 0.7}
PRESETS = {
    "A B": {"tiny": 0.1},
    "A%20B": {"tiny": 0.2},
    "Café ✓": {"tiny": 0.00012345678, "small": 0.000121967656},
    'Quote "x"': {"tiny": 0.000003141, "small": 0.00000012345678},
    "Back\\slash": {"cutoff": 20, "small": 0.33333334, "third": 0.33333334},
    "Hash#tag": {"cutoff": 20000, "mode": 2, "tiny": 0.104274996, "third": 0, "low_end": 1},
    "Tab\there": {"big": -99999, "tiny": 0.00000098765432, "cutoff": 15903.7705},
    "New\nline": {"mode": 1, "cutoff": 123.456},
    "a/b": {"cutoff": 19999.998, "tiny": 0.99999994, "low_end": 0.7},
}
# Each port's default, minimum and maximum, as floats, which is how lilv reads them.
RANGES = {"tiny": (0.5, 0, 1), "small": (0.00012345678, 0.00000012345678, 0.5), "cutoff": (1000, 20, 20000), "mode": (0, 0, 2), "big": (0, -100000, 100000), "third": (0.33333334, 0, 0.33333334), "low_end": (0.7, 0.7, 1)}
RANGES = {k: tuple(f32(x) for x in v) for k, v in RANGES.items()}

failures = []
def check(ok, what):
    if not ok: failures.append(what)

L = ctypes.CDLL("liblilv-0.so.0")
P = ctypes.c_void_p
def fn(name, result, *args):
    f = getattr(L, name); f.restype = result; f.argtypes = list(args); return f
world_new = fn("lilv_world_new", P)
load_all = fn("lilv_world_load_all", None, P)
all_plugins = fn("lilv_world_get_all_plugins", P, P)
new_uri = fn("lilv_new_uri", P, P, ctypes.c_char_p)
plugin_by_uri = fn("lilv_plugins_get_by_uri", P, P, P)
num_ports = fn("lilv_plugin_get_num_ports", ctypes.c_uint32, P)
port_by_index = fn("lilv_plugin_get_port_by_index", P, P, ctypes.c_uint32)
port_symbol = fn("lilv_port_get_symbol", P, P, P)
port_range = fn("lilv_port_get_range", None, P, P, ctypes.POINTER(P), ctypes.POINTER(P), ctypes.POINTER(P))
related = fn("lilv_plugin_get_related", P, P, P)
load_resource = fn("lilv_world_load_resource", ctypes.c_int, P, P)
find_nodes = fn("lilv_world_find_nodes", P, P, P, P, P)
world_get = fn("lilv_world_get", P, P, P, P, P)
nodes_begin = fn("lilv_nodes_begin", P, P)
nodes_get = fn("lilv_nodes_get", P, P, P)
nodes_next = fn("lilv_nodes_next", P, P, P)
nodes_is_end = fn("lilv_nodes_is_end", ctypes.c_bool, P, P)
as_string = fn("lilv_node_as_string", ctypes.c_char_p, P)
as_float = fn("lilv_node_as_float", ctypes.c_float, P)
is_float = fn("lilv_node_is_float", ctypes.c_bool, P)
is_int = fn("lilv_node_is_int", ctypes.c_bool, P)

def text(node): return as_string(node).decode("utf-8")
def number(node):
    # lilv gives a float, as a host's port value is.
    check(bool(node) and (is_float(node) or is_int(node)), "a value that isn't a number")
    return float(as_float(node)) if node else None
def each(nodes):
    out = []
    i = nodes_begin(nodes)
    while not nodes_is_end(nodes, i):
        out.append(nodes_get(nodes, i))
        i = nodes_next(nodes, i)
    return out

world = world_new()
load_all(world)
uri_of = lambda u: new_uri(world, u.encode())
PSET, LV2, RDFS = "http://lv2plug.in/ns/ext/presets#", "http://lv2plug.in/ns/lv2core#", "http://www.w3.org/2000/01/rdf-schema#"
plugin = plugin_by_uri(all_plugins(world), uri_of(URI))
if not plugin: sys.exit(f"lilv finds no {URI}: is LV2_PATH right?")

for i in range(num_ports(plugin)):
    port = port_by_index(plugin, i)
    symbol = text(port_symbol(plugin, port))
    if symbol not in RANGES: continue
    default, minimum, maximum = P(), P(), P()
    port_range(plugin, port, ctypes.byref(default), ctypes.byref(minimum), ctypes.byref(maximum))
    got = (number(default), number(minimum), number(maximum))
    check(got == RANGES[symbol], f"port {symbol}: default, minimum, maximum {got}, want {RANGES[symbol]}")

seen = {}
for preset in each(related(plugin, uri_of(PSET + "Preset"))):
    uri = text(preset)
    load_resource(world, preset)
    labels = [text(n) for n in each(find_nodes(world, preset, uri_of(RDFS + "label"), None))]
    values = {}
    for port in each(find_nodes(world, preset, uri_of(LV2 + "port"), None)):
        values[text(world_get(world, port, uri_of(LV2 + "symbol"), None))] = number(world_get(world, port, uri_of(PSET + "value"), None))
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

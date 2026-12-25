/* A host written in C on lilv, the LV2 project's own host library, which reads the bundles' Turtle as every lilv-based
   host (Ardour, Carla, jalv, Qtractor) does, and runs the plugins through it. Run by tests/lv2_c_host/run.jai, which
   gives it an LV2 path of the built bundles and the LV2 specifications:

       host <dir with Gain.lv2, Probe.lv2 and Delay.lv2>:<dir with the specifications>

   Values worked out independently: 10^(-6.0206/20) = 0.49999999501, FNV-1a("gain_db") = 0x046C1BF5 (Python), and the
   state bytes from the layout in state.jai; the delay is floor(48000 / 1000) = 48 samples. */
#include <lilv/lilv.h>
#include <lv2/atom/atom.h>
#include <lv2/atom/util.h>
#include <lv2/buf-size/buf-size.h>
#include <lv2/core/lv2.h>
#include <lv2/midi/midi.h>
#include <lv2/options/options.h>
#include <lv2/state/state.h>
#include <lv2/ui/ui.h>
#include <lv2/urid/urid.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failures = 0;
#define CHECK(cond, ...) do { if (!(cond)) { failures++; printf("FAIL %s:%d: ", __FILE__, __LINE__); printf(__VA_ARGS__); printf("\n"); } } while (0)

/* ---- URID map ---- */
static char* uris[256];
static int n_uris = 0;
static LV2_URID map_uri(LV2_URID_Map_Handle h, const char* uri) {
    (void) h;
    for (int i = 0; i < n_uris; i++) if (!strcmp(uris[i], uri)) return (LV2_URID) (i + 1);
    uris[n_uris] = (char*) malloc(strlen(uri) + 1);
    strcpy(uris[n_uris], uri);
    return (LV2_URID) ++n_uris;
}
static const char* unmap_uri(LV2_URID_Unmap_Handle h, LV2_URID u) { (void) h; return u >= 1 && (int) u <= n_uris ? uris[u - 1] : NULL; }
static LV2_URID_Map map = {NULL, map_uri};
static LV2_URID_Unmap unmap = {NULL, unmap_uri};

static LilvWorld* world;
static int32_t max_block = 512;
static LV2_Options_Option options[2];
static LV2_Feature map_f = {LV2_URID__map, &map}, unmap_f = {LV2_URID__unmap, &unmap}, opts_f = {LV2_OPTIONS__options, options},
                   bounded_f = {LV2_BUF_SIZE__boundedBlockLength, NULL};
static const LV2_Feature* features[] = {&map_f, &unmap_f, &opts_f, &bounded_f, NULL};

static const LilvPlugin* find(const char* uri) {
    LilvNode* u = lilv_new_uri(world, uri);
    const LilvPlugin* p = lilv_plugins_get_by_uri(lilv_world_get_all_plugins(world), u);
    lilv_node_free(u);
    CHECK(p != NULL, "lilv found no plugin %s", uri);
    return p;
}

static int is_a(const LilvPlugin* p, const LilvPort* port, const char* class_uri) {
    LilvNode* c = lilv_new_uri(world, class_uri);
    int r = lilv_port_is_a(p, port, c);
    lilv_node_free(c);
    return r;
}

static int has_property(const LilvPlugin* p, const LilvPort* port, const char* uri) {
    LilvNode* n = lilv_new_uri(world, uri);
    int r = lilv_port_has_property(p, port, n);
    lilv_node_free(n);
    return r;
}

static const LilvPort* port_by_symbol(const LilvPlugin* p, const char* symbol) {
    LilvNode* s = lilv_new_string(world, symbol);
    const LilvPort* port = lilv_plugin_get_port_by_symbol(p, s);
    lilv_node_free(s);
    CHECK(port != NULL, "no port %s", symbol);
    return port;
}

/* ---- State through the plugin's own interface ---- */
static uint8_t saved[256];
static size_t saved_size;
static uint32_t saved_type, saved_key;
static LV2_State_Status store(LV2_State_Handle h, uint32_t key, const void* value, size_t size, uint32_t type, uint32_t flags) {
    (void) h; (void) flags;
    saved_key = key; saved_type = type;
    saved_size = size < sizeof saved ? size : sizeof saved;
    memcpy(saved, value, saved_size);
    return LV2_STATE_SUCCESS;
}
static const void* retrieve(LV2_State_Handle h, uint32_t key, size_t* size, uint32_t* type, uint32_t* flags) {
    (void) h;
    if (key != saved_key) return NULL;
    *size = saved_size; *type = saved_type; *flags = LV2_STATE_IS_POD | LV2_STATE_IS_PORTABLE;
    return saved;
}

/* ---- Port values for lilv_state ---- */
static float* control_values;
static const void* get_value(const char* symbol, void* data, uint32_t* size, uint32_t* type) {
    const LilvPlugin* p = (const LilvPlugin*) data;
    const LilvPort* port = port_by_symbol(p, symbol);
    *size = sizeof(float);
    *type = map_uri(NULL, LV2_ATOM__Float);
    return &control_values[lilv_port_get_index(p, port)];
}
static void set_value(const char* symbol, void* data, const void* value, uint32_t size, uint32_t type) {
    (void) data; (void) symbol; (void) value; (void) size; (void) type;   /* ports stay where they are: the state alone decides */
}

static void gain(void) {
    const char* URI = "urn:jai-libs:audio-plugin:org.jai-libs.audio-plugin.gain";
    const LilvPlugin* p = find(URI);
    if (!p) return;
    LilvNode* name = lilv_plugin_get_name(p);
    CHECK(!strcmp(lilv_node_as_string(name), "Jai Gain"), "name %s", lilv_node_as_string(name));
    lilv_node_free(name);
    CHECK(!strcmp(lilv_node_as_uri(lilv_plugin_class_get_uri(lilv_plugin_get_class(p))), LV2_CORE__UtilityPlugin), "class %s",
          lilv_node_as_uri(lilv_plugin_class_get_uri(lilv_plugin_get_class(p))));
    CHECK(lilv_plugin_get_num_ports(p) == 6, "%u ports", lilv_plugin_get_num_ports(p));
    LilvNode* state_iface = lilv_new_uri(world, LV2_STATE__interface);
    CHECK(lilv_plugin_has_extension_data(p, state_iface), "no state:interface");
    lilv_node_free(state_iface);
    LilvNodes* required = lilv_plugin_get_required_features(p);
    CHECK(lilv_nodes_size(required) == 0, "%u required features: an effect with no MIDI needs none", lilv_nodes_size(required));
    lilv_nodes_free(required);

    const LilvPort* g = port_by_symbol(p, "gain_db");
    CHECK(lilv_port_get_index(p, g) == 4, "gain_db is port %u", lilv_port_get_index(p, g));
    CHECK(is_a(p, g, LV2_CORE__ControlPort) && is_a(p, g, LV2_CORE__InputPort), "gain_db isn't a control input");
    LilvNode *def, *min, *max;
    lilv_port_get_range(p, g, &def, &min, &max);
    CHECK(lilv_node_as_float(def) == 0 && lilv_node_as_float(min) == -60 && lilv_node_as_float(max) == 24, "range %g %g %g",
          lilv_node_as_float(def), lilv_node_as_float(min), lilv_node_as_float(max));
    lilv_node_free(def); lilv_node_free(min); lilv_node_free(max);
    for (int i = 0; i < 4; i++) {
        const LilvPort* port = lilv_plugin_get_port_by_index(p, i);
        CHECK(is_a(p, port, LV2_CORE__AudioPort), "port %d isn't audio", i);
        CHECK(is_a(p, port, i < 2 ? LV2_CORE__InputPort : LV2_CORE__OutputPort), "port %d direction", i);
    }

    /* The editor, in the same binary, as this platform's UI class. */
    LilvUIs* uis = lilv_plugin_get_uis(p);
    CHECK(lilv_uis_size(uis) == 1, "%u UIs", lilv_uis_size(uis));
    LILV_FOREACH (uis, i, uis) {
        const LilvUI* ui = lilv_uis_get(uis, i);
#if defined(__APPLE__)
        const char* ui_class = LV2_UI__CocoaUI;
#elif defined(_WIN32)
        const char* ui_class = LV2_UI__WindowsUI;
#else
        const char* ui_class = LV2_UI__X11UI;
#endif
        LilvNode* c = lilv_new_uri(world, ui_class);
        CHECK(lilv_ui_is_a(ui, c), "the UI isn't a %s", ui_class);
        lilv_node_free(c);
        CHECK(!strcmp(lilv_node_as_uri(lilv_ui_get_binary_uri(ui)), lilv_node_as_uri(lilv_plugin_get_library_uri(p))), "UI binary differs");
    }
    lilv_uis_free(uis);

    /* -6.0206 dB halves a ramp. */
    LilvInstance* inst = lilv_plugin_instantiate(p, 48000, features);
    CHECK(inst != NULL, "instantiate failed");
    if (!inst) return;
    float in[2][256], out[2][256], gain_db = -6.0206f;
    for (int c = 0; c < 2; c++) for (int i = 0; i < 256; i++) in[c][i] = (c + 1) * (i + 1) / 256.0f;
    for (int c = 0; c < 2; c++) { lilv_instance_connect_port(inst, c, in[c]); lilv_instance_connect_port(inst, 2 + c, out[c]); }
    lilv_instance_connect_port(inst, 4, &gain_db);
    lilv_instance_activate(inst);
    lilv_instance_run(inst, 256);
    double worst = 0;
    for (int c = 0; c < 2; c++) for (int i = 0; i < 256; i++) { double e = fabs(out[c][i] - in[c][i] * 0.49999999501); if (e > worst) worst = e; }
    CHECK(worst < 1e-6, "-6.0206 dB is off by %g", worst);
    /* A run longer than maxBlockLength is split, not cut. Every audio port needs the room: the plugin writes them all. */
    float long_in[2][1500], long_out[2][1500];
    for (int c = 0; c < 2; c++) {
        for (int i = 0; i < 1500; i++) long_in[c][i] = 1;
        lilv_instance_connect_port(inst, c, long_in[c]);
        lilv_instance_connect_port(inst, 2 + c, long_out[c]);
    }
    lilv_instance_run(inst, 1500);
    for (int c = 0; c < 2; c++)
        CHECK(fabsf(long_out[c][1499] - 0.5f) < 1e-6 && fabsf(long_out[c][700] - 0.5f) < 1e-6, "a 1500-frame run gives %g at 1499 on channel %d", long_out[c][1499], c);

    /* The state: the core's bytes, as an atom:Chunk under the plugin's key. */
    const LV2_State_Interface* si = (const LV2_State_Interface*) lilv_instance_get_extension_data(inst, LV2_STATE__interface);
    CHECK(si != NULL, "no state interface");
    if (si) {
        CHECK(si->save(lilv_instance_get_handle(inst), store, NULL, LV2_STATE_IS_POD | LV2_STATE_IS_PORTABLE, features) == LV2_STATE_SUCCESS, "save failed");
        double v = -6.0206f;   /* the port's float, as the core holds it */
        uint8_t want[28] = {'J', 'A', 'P', 'S', 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0xF5, 0x1B, 0x6C, 0x04};
        memcpy(want + 20, &v, 8);
        CHECK(saved_size == 28 && !memcmp(saved, want, 28), "state is %zu bytes, not the documented 28", saved_size);
        CHECK(saved_type == map_uri(NULL, LV2_ATOM__Chunk), "state type %s", unmap_uri(NULL, saved_type));
        CHECK(!strcmp(unmap_uri(NULL, saved_key), "urn:jai-libs:audio-plugin:org.jai-libs.audio-plugin.gain#state"), "state key %s", unmap_uri(NULL, saved_key));
    }
    lilv_instance_deactivate(inst);

    /* Restored into a new instance whose port stays at its default: the state's value is what plays. */
    LilvInstance* second = lilv_plugin_instantiate(p, 48000, features);
    float zero_db = 0;
    if (si && second) {
        const LV2_State_Interface* si2 = (const LV2_State_Interface*) lilv_instance_get_extension_data(second, LV2_STATE__interface);
        CHECK(si2->restore(lilv_instance_get_handle(second), retrieve, NULL, 0, features) == LV2_STATE_SUCCESS, "restore failed");
        for (int c = 0; c < 2; c++) { lilv_instance_connect_port(second, c, in[c]); lilv_instance_connect_port(second, 2 + c, out[c]); }
        lilv_instance_connect_port(second, 4, &zero_db);
        lilv_instance_activate(second);
        lilv_instance_run(second, 256);
        CHECK(fabs(out[0][255] - in[0][255] * 0.49999999501) < 1e-6, "after restore, %g for %g", out[0][255], in[0][255]);
        /* Then the host moves the port: that wins. */
        zero_db = -60;
        lilv_instance_run(second, 256);
        CHECK(fabs(out[0][255] - in[0][255] * 0.001) < 1e-6, "after moving the port to -60 dB, %g", out[0][255]);
        /* A bad state is refused. */
        saved[0] = 'X';
        CHECK(si2->restore(lilv_instance_get_handle(second), retrieve, NULL, 0, features) != LV2_STATE_SUCCESS, "a bad state was taken");
        lilv_instance_deactivate(second);
        lilv_instance_free(second);
    }

    /* lilv's own state, as hosts save presets and sessions: from one instance, into another. */
    float values[5] = {0, 0, 0, 0, -12};
    control_values = values;
    gain_db = -12;
    LilvInstance* third = lilv_plugin_instantiate(p, 48000, features);
    lilv_instance_connect_port(third, 4, &gain_db);
    for (int c = 0; c < 2; c++) { lilv_instance_connect_port(third, c, in[c]); lilv_instance_connect_port(third, 2 + c, out[c]); }
    lilv_instance_activate(third);
    lilv_instance_run(third, 16);
    LilvState* state = lilv_state_new_from_instance(p, third, &map, NULL, NULL, NULL, NULL, get_value, (void*) p, LV2_STATE_IS_POD | LV2_STATE_IS_PORTABLE, features);
    CHECK(state != NULL, "lilv_state_new_from_instance failed");
    char* text = state ? lilv_state_to_string(world, &map, &unmap, state, "urn:test:state", NULL) : NULL;
    CHECK(text && strstr(text, "gain#state"), "lilv's state has no plugin property:\n%s", text ? text : "(none)");
    lilv_instance_deactivate(third);
    LilvInstance* fourth = lilv_plugin_instantiate(p, 48000, features);
    if (state && fourth) {
        lilv_state_restore(state, fourth, set_value, NULL, 0, features);
        float zero = 0;
        lilv_instance_connect_port(fourth, 4, &zero);
        for (int c = 0; c < 2; c++) { lilv_instance_connect_port(fourth, c, in[c]); lilv_instance_connect_port(fourth, 2 + c, out[c]); }
        lilv_instance_activate(fourth);
        lilv_instance_run(fourth, 256);
        double want = in[0][255] * pow(10, -12 / 20.0);
        CHECK(fabs(out[0][255] - want) < 1e-6, "lilv's state restored gives %g, not %g", out[0][255], want);
        lilv_instance_deactivate(fourth);
    }
    if (text) lilv_free(text);
    if (state) lilv_state_free(state);
    if (fourth) lilv_instance_free(fourth);
    lilv_instance_free(third);
    lilv_instance_free(inst);
    printf("gain: done\n");
}

/* An atom sequence buffer: header, then events. */
typedef struct { LV2_Atom_Sequence seq; uint8_t room[4096]; } Sequence_Buffer;

static void add_midi(Sequence_Buffer* b, int64_t frames, uint8_t s, uint8_t d1, uint8_t d2) {
    struct { LV2_Atom_Event e; uint8_t msg[3]; } ev;
    ev.e.time.frames = frames;
    ev.e.body.size = 3;
    ev.e.body.type = map_uri(NULL, LV2_MIDI__MidiEvent);
    ev.msg[0] = s; ev.msg[1] = d1; ev.msg[2] = d2;
    lv2_atom_sequence_append_event(&b->seq, sizeof(b->room) + sizeof(LV2_Atom_Sequence_Body), &ev.e);
}

static void probe(void) {
    const LilvPlugin* p = find("urn:jai-libs:audio-plugin:org.jai-libs.audio-plugin.probe");
    if (!p) return;
    CHECK(!strcmp(lilv_node_as_uri(lilv_plugin_class_get_uri(lilv_plugin_get_class(p))), LV2_CORE__InstrumentPlugin), "class");
    CHECK(lilv_plugin_get_num_ports(p) == 10, "%u ports", lilv_plugin_get_num_ports(p));
    const LilvPort* ev_in = port_by_symbol(p, "events_in");
    const LilvPort* ev_out = port_by_symbol(p, "events_out");
    CHECK(is_a(p, ev_in, LV2_ATOM__AtomPort) && is_a(p, ev_in, LV2_CORE__InputPort), "events_in");
    CHECK(is_a(p, ev_out, LV2_ATOM__AtomPort) && is_a(p, ev_out, LV2_CORE__OutputPort), "events_out");
    LilvNode* midi = lilv_new_uri(world, LV2_MIDI__MidiEvent);
    CHECK(lilv_port_supports_event(p, ev_in, midi) && lilv_port_supports_event(p, ev_out, midi), "MIDI not supported");
    lilv_node_free(midi);

    const LilvPort* mode = port_by_symbol(p, "mode");
    CHECK(has_property(p, mode, LV2_CORE__enumeration) && has_property(p, mode, LV2_CORE__integer), "mode isn't an integer enumeration");
    LilvScalePoints* points = lilv_port_get_scale_points(p, mode);
    CHECK(lilv_scale_points_size(points) == 3, "%u scale points", lilv_scale_points_size(points));
    int found = 0;
    LILV_FOREACH (scale_points, i, points) {
        const LilvScalePoint* sp = lilv_scale_points_get(points, i);
        if (!strcmp(lilv_node_as_string(lilv_scale_point_get_label(sp)), "Hard Clip") && lilv_node_as_float(lilv_scale_point_get_value(sp)) == 2) found = 1;
    }
    CHECK(found, "no Hard Clip at 2");
    lilv_scale_points_free(points);
    CHECK(has_property(p, port_by_symbol(p, "enabled"), LV2_CORE__toggled), "enabled isn't toggled");
    const LilvPort* spare = port_by_symbol(p, "spare");
    CHECK(has_property(p, spare, "http://lv2plug.in/ns/ext/port-props#notOnGUI") && has_property(p, spare, "http://lv2plug.in/ns/ext/port-props#notAutomatic"), "spare's properties");

    LilvInstance* inst = lilv_plugin_instantiate(p, 48000, features);
    CHECK(inst != NULL, "instantiate failed");
    if (!inst) return;
    float out[2][256];
    float level = 0.25f, mode_v = 1, steps = 3, enabled = 1, spare_v = 0;
    Sequence_Buffer in_seq, out_seq;
    memset(&in_seq, 0, sizeof in_seq);
    in_seq.seq.atom.type = map_uri(NULL, LV2_ATOM__Sequence);
    in_seq.seq.atom.size = sizeof(LV2_Atom_Sequence_Body);
    add_midi(&in_seq, 40, 0x90, 60, 100);
    add_midi(&in_seq, 90, 0x80, 60, 0);
    add_midi(&in_seq, 150, 0xB0, 7, 99);
    out_seq.seq.atom.type = 0;
    out_seq.seq.atom.size = sizeof(out_seq.room);
    lilv_instance_connect_port(inst, 0, out[0]);
    lilv_instance_connect_port(inst, 1, out[1]);
    lilv_instance_connect_port(inst, 2, &in_seq);
    lilv_instance_connect_port(inst, 3, &out_seq);
    lilv_instance_connect_port(inst, 4, &level);
    lilv_instance_connect_port(inst, 5, &mode_v);
    lilv_instance_connect_port(inst, 6, &steps);
    lilv_instance_connect_port(inst, 7, &enabled);
    lilv_instance_connect_port(inst, 8, &spare_v);
    lilv_instance_activate(inst);
    lilv_instance_run(inst, 256);
    CHECK(out[0][0] == 0.25f && out[0][255] == 0.25f, "level shows %g", out[0][0]);
    CHECK(out[1][39] == 0 && out[1][40] == 60 / 128.0f && out[1][89] == 60 / 128.0f && out[1][90] == 0, "the note shows at %g %g %g %g",
          out[1][39], out[1][40], out[1][89], out[1][90]);
    /* The control change comes back at its frame; NOTE_END has no MIDI form, so nothing else does. */
    int events = 0, cc_frame = -1;
    LV2_ATOM_SEQUENCE_FOREACH (&out_seq.seq, ev) {
        const uint8_t* m = (const uint8_t*) (ev + 1);
        events++;
        if (ev->body.type == map_uri(NULL, LV2_MIDI__MidiEvent) && ev->body.size == 3 && m[0] == 0xB0 && m[1] == 7 && m[2] == 99) cc_frame = (int) ev->time.frames;
    }
    CHECK(out_seq.seq.atom.type == map_uri(NULL, LV2_ATOM__Sequence), "the output isn't a sequence");
    CHECK(events == 1 && cc_frame == 150, "%d events out, the control change at %d", events, cc_frame);
    lilv_instance_deactivate(inst);
    lilv_instance_free(inst);
    printf("probe: done\n");
}

static void delay(void) {
    const LilvPlugin* p = find("urn:jai-libs:audio-plugin:org.jai-libs.audio-plugin.delay");
    if (!p) return;
    CHECK(lilv_plugin_has_latency(p), "no latency port");
    uint32_t latency_port = lilv_plugin_get_latency_port_index(p);
    const LilvPort* lp = lilv_plugin_get_port_by_index(p, latency_port);
    CHECK(lp && is_a(p, lp, LV2_CORE__OutputPort) && is_a(p, lp, LV2_CORE__ControlPort), "the latency port isn't a control output");
    uint32_t n = lilv_plugin_get_num_ports(p);
    LilvInstance* inst = lilv_plugin_instantiate(p, 48000, features);
    if (!inst) { CHECK(0, "instantiate failed"); return; }
    float in[256] = {0}, out[2][256], zeros[256] = {0}, latency = -1, controls[16] = {0};
    in[10] = 1;
    for (uint32_t i = 0; i < n; i++) {
        const LilvPort* port = lilv_plugin_get_port_by_index(p, i);
        if (i == latency_port) lilv_instance_connect_port(inst, i, &latency);
        else if (is_a(p, port, LV2_CORE__AudioPort) && is_a(p, port, LV2_CORE__InputPort)) lilv_instance_connect_port(inst, i, i == 0 ? in : zeros);
        else if (is_a(p, port, LV2_CORE__AudioPort)) lilv_instance_connect_port(inst, i, out[i % 2]);
        else {
            /* Controls at their lv2:default, as a host starts them: the mix is 1, all delayed. */
            LilvNode *def, *min, *max;
            lilv_port_get_range(p, port, &def, &min, &max);
            controls[i] = def ? lilv_node_as_float(def) : 0;
            lilv_node_free(def); lilv_node_free(min); lilv_node_free(max);
            lilv_instance_connect_port(inst, i, &controls[i]);
        }
    }
    lilv_instance_activate(inst);
    lilv_instance_run(inst, 256);
    CHECK(latency == 48, "latency %g, not 48", latency);
    int peak = -1;
    for (int i = 0; i < 256; i++) if (out[0][i] == 1) peak = i;
    CHECK(peak == 58, "the impulse at 10 comes out at %d, not 58", peak);
    lilv_instance_deactivate(inst);
    lilv_instance_free(inst);
    printf("delay: done\n");
}

/* tests/param_scales: lilv sees pprops:logarithmic on the log parameter and on nothing else. */
static void scales(void) {
    const LilvPlugin* p = find("urn:jai-libs:audio-plugin:org.jai-libs.audio-plugin.scales");
    if (!p) return;
    const char* logarithmic = "http://lv2plug.in/ns/ext/port-props#logarithmic";
    CHECK(has_property(p, port_by_symbol(p, "cutoff"), logarithmic), "cutoff, scale=log, isn't logarithmic");
    CHECK(!has_property(p, port_by_symbol(p, "amount"), logarithmic), "amount, a skew, is logarithmic");
    CHECK(!has_property(p, port_by_symbol(p, "shape"), logarithmic), "shape, scale=exp, is logarithmic");
    CHECK(!has_property(p, port_by_symbol(p, "mix"), logarithmic), "mix, linear, is logarithmic");
    printf("scales: done\n");
}

int main(int argc, char** argv) {
    if (argc < 2) { printf("usage: host <LV2_PATH>\n"); return 2; }
    setvbuf(stdout, NULL, _IOLBF, 0);   /* so a crash in a plugin or lilv doesn't lose the lines before it */
    options[0] = (LV2_Options_Option) {LV2_OPTIONS_INSTANCE, 0, map_uri(NULL, LV2_BUF_SIZE__maxBlockLength), sizeof(int32_t), map_uri(NULL, LV2_ATOM__Int), &max_block};
    memset(&options[1], 0, sizeof options[1]);
    world = lilv_world_new();
    LilvNode* path = lilv_new_string(world, argv[1]);
    lilv_world_set_option(world, LILV_OPTION_LV2_PATH, path);
    lilv_node_free(path);
    lilv_world_load_all(world);
    gain();
    probe();
    delay();
    scales();
    lilv_world_free(world);
    if (failures) { printf("%d checks failed\n", failures); return 1; }
    printf("all checks passed\n");
    return 0;
}

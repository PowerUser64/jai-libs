// The Turtle a host reads before it loads the plugin: manifest.ttl, which says what's in the bundle, and <name>.ttl,
// the plugin's ports and features. Written from the Plugin_Info and parameter list that the adapter serves, by the
// same [lv2_ports] as the adapter's port table, so the two agree. Runs at compile time (export_lv2.jai) and at run time.

// The prefix a plugin with presets adds, leaving the files of one with none as they are.
TTL_PRESET_PREFIX :: "@prefix pset:   <http://lv2plug.in/ns/ext/presets#> .\n\n";

// A preset's own URI: the plugin's, then `#preset-` and its name, percent-encoded so that each preset's is its own (see
// [preset_uri_name]; collect_presets stops a build where two would be the same). Temporary.
lv2_preset_uri :: (info: Plugin_Info, preset: Preset_Info) -> string {
    return ttl_iri(tprint("%#preset-%", lv2_plugin_uri(info), preset_uri_name(preset.name)));
}

// The prefixes every file uses.
TTL_PREFIXES :: #string END
@prefix atom:   <http://lv2plug.in/ns/ext/atom#> .
@prefix bufsz:  <http://lv2plug.in/ns/ext/buf-size#> .
@prefix doap:   <http://usefulinc.com/ns/doap#> .
@prefix foaf:   <http://xmlns.com/foaf/0.1/> .
@prefix lv2:    <http://lv2plug.in/ns/lv2core#> .
@prefix midi:   <http://lv2plug.in/ns/ext/midi#> .
@prefix opts:   <http://lv2plug.in/ns/ext/options#> .
@prefix pprops: <http://lv2plug.in/ns/ext/port-props#> .
@prefix rdf:    <http://www.w3.org/1999/02/22-rdf-syntax-ns#> .
@prefix rdfs:   <http://www.w3.org/2000/01/rdf-schema#> .
@prefix state:  <http://lv2plug.in/ns/ext/state#> .
@prefix ui:     <http://lv2plug.in/ns/extensions/ui#> .
@prefix units:  <http://lv2plug.in/ns/extensions/units#> .
@prefix urid:   <http://lv2plug.in/ns/ext/urid#> .

END

// manifest.ttl: the plugin, its binary and its data file, and the editor, which is in the same binary.
lv2_manifest_ttl :: (info: Plugin_Info, binary: string, data_file: string, presets: [] Preset_Info = .[]) -> string {
    b: String_Builder;
    b.allocator = temp;
    append(*b, TTL_PREFIXES);
    if presets append(*b, TTL_PRESET_PREFIX);
    uri := ttl_iri(lv2_plugin_uri(info));
    print_to_builder(*b, "<%>\n    a lv2:Plugin ;\n    lv2:binary <%> ;\n    rdfs:seeAlso <%> .\n", uri, ttl_iri_path(binary), ttl_iri_path(data_file));
    if LV2_UI_CLASS {
        print_to_builder(*b, "\n<%>\n    a ui:% ;\n    lv2:binary <%> ;\n    rdfs:seeAlso <%> .\n", ttl_iri(lv2_ui_uri(info)), LV2_UI_CLASS, ttl_iri_path(binary), ttl_iri_path(data_file));
    }
    for presets {
        print_to_builder(*b, "\n<%>\n    a pset:Preset ;\n    lv2:appliesTo <%> ;\n    rdfs:seeAlso <%> .\n", lv2_preset_uri(info, it), uri, ttl_iri_path(data_file));
    }
    return builder_to_string(*b,, temp);
}

// <name>.ttl: the plugin's description and ports, and its editor's features, and any presets: each a pset:Preset, with
// the value of each control port it sets, for a host to set them, as it does for a preset of its own.
lv2_plugin_ttl :: (info: Plugin_Info, params: [] Param_Info, has_latency: bool, presets: [] Preset_Info = .[]) -> string {
    b: String_Builder;
    b.allocator = temp;
    append(*b, TTL_PREFIXES);
    if presets append(*b, TTL_PRESET_PREFIX);
    uri := ttl_iri(lv2_plugin_uri(info));
    print_to_builder(*b, "<%>\n    a %", uri, join(..lv2_classes(info), separator = ", ",, temp));
    print_to_builder(*b, " ;\n    doap:name %", ttl_string(info.name));
    print_to_builder(*b, " ;\n    doap:maintainer [ foaf:name % ", ttl_string(info.vendor));
    if info.url print_to_builder(*b, "; foaf:homepage <%> ", ttl_iri(info.url));
    append(*b, "]");
    if info.description print_to_builder(*b, " ;\n    rdfs:comment %", ttl_string(info.description));
    minor, micro := lv2_version(info);
    print_to_builder(*b, " ;\n    lv2:minorVersion % ;\n    lv2:microVersion %", minor, micro);
    // urid:map is needed for MIDI; without MIDI ports, only for the state, which a host without a map can't keep anyway.
    if takes_notes_info(info) || sends_notes_info(info) {
        append(*b, " ;\n    lv2:requiredFeature urid:map");
        append(*b, " ;\n    lv2:optionalFeature lv2:hardRTCapable, opts:options, bufsz:boundedBlockLength");
    } else {
        append(*b, " ;\n    lv2:optionalFeature urid:map, lv2:hardRTCapable, opts:options, bufsz:boundedBlockLength");
    }
    append(*b, " ;\n    opts:supportedOption bufsz:maxBlockLength, bufsz:nominalBlockLength");
    append(*b, " ;\n    lv2:extensionData state:interface");
    if LV2_UI_CLASS print_to_builder(*b, " ;\n    ui:ui <%>", ttl_iri(lv2_ui_uri(info)));

    ports := lv2_ports(info, params, has_latency,, temp);
    for port: ports {
        append(*b, ifx it_index == 0 then " ;\n    lv2:port [\n" else " , [\n");
        if port.kind == {
            case .AUDIO_IN;   append(*b, "        a lv2:InputPort, lv2:AudioPort ;\n");
            case .AUDIO_OUT;  append(*b, "        a lv2:OutputPort, lv2:AudioPort ;\n");
            case .SIDECHAIN_IN; append(*b, "        a lv2:InputPort, lv2:AudioPort ;\n        lv2:portProperty lv2:isSideChain, lv2:connectionOptional ;\n");
            case .EVENTS_IN;  append(*b, "        a lv2:InputPort, atom:AtomPort ;\n        atom:bufferType atom:Sequence ;\n        atom:supports midi:MidiEvent ;\n        lv2:designation lv2:control ;\n");
            case .EVENTS_OUT; append(*b, "        a lv2:OutputPort, atom:AtomPort ;\n        atom:bufferType atom:Sequence ;\n        atom:supports midi:MidiEvent ;\n");
            case .LATENCY;    append(*b, "        a lv2:OutputPort, lv2:ControlPort ;\n        lv2:designation lv2:latency ;\n        lv2:portProperty lv2:reportsLatency, lv2:integer, pprops:notOnGUI ;\n        lv2:minimum 0 ;\n        lv2:maximum 192000 ;\n        lv2:default 0 ;\n");
            case .PARAM_IN;   append(*b, "        a lv2:InputPort, lv2:ControlPort ;\n");
            case .PARAM_OUT;  append(*b, "        a lv2:OutputPort, lv2:ControlPort ;\n");
            case .FREEWHEEL;  append(*b, "        a lv2:InputPort, lv2:ControlPort ;\n        lv2:designation lv2:freeWheeling ;\n        lv2:portProperty lv2:toggled, lv2:connectionOptional, pprops:notOnGUI ;\n        lv2:minimum 0 ;\n        lv2:maximum 1 ;\n        lv2:default 0 ;\n");
            case .ENABLED;    append(*b, "        a lv2:InputPort, lv2:ControlPort ;\n        lv2:designation lv2:enabled ;\n        lv2:portProperty lv2:toggled, lv2:connectionOptional, pprops:notOnGUI ;\n        lv2:minimum 0 ;\n        lv2:maximum 1 ;\n        lv2:default 1 ;\n");
        }
        print_to_builder(*b, "        lv2:index % ;\n        lv2:symbol \"%\" ;\n        lv2:name %", it_index, port.symbol, ttl_string(port.name));
        if port.kind == .PARAM_IN || port.kind == .PARAM_OUT {
            p := params[port.param];
            print_to_builder(*b, " ;\n        lv2:default % ;\n        lv2:minimum % ;\n        lv2:maximum %", ttl_number(p.default_value), ttl_number(p.min), ttl_number(p.max));
            properties: [..] string;
            properties.allocator = temp;
            if p.kind == .BOOL array_add(*properties, "lv2:toggled");
            else if p.flags & .STEPPED array_add(*properties, "lv2:integer");
            if p.flags & .ENUM array_add(*properties, "lv2:enumeration");
            if p.flags & .HIDDEN array_add(*properties, "pprops:notOnGUI");
            if !(p.flags & .AUTOMATABLE) array_add(*properties, "pprops:notAutomatic");
            if p.scale == .LOG array_add(*properties, "pprops:logarithmic");   // LV2 has no property for a skew or Faust's exp
            if properties print_to_builder(*b, " ;\n        lv2:portProperty %", join(..properties, separator = ", ",, temp));
            if p.flags & .ENUM {
                for name, i: p.enum_names {
                    append(*b, ifx i == 0 then " ;\n        lv2:scalePoint " else " ,\n            ");
                    print_to_builder(*b, "[ rdfs:label % ; rdf:value % ]", ttl_string(name), ttl_number(p.min + i));
                }
            }
            unit := lv2_unit(p.unit);
            if unit print_to_builder(*b, " ;\n        units:unit %", unit);
            else if p.unit {
                // units:render is a printf format: "%.2f steps", with a % in the unit doubled.
                digits := ifx p.flags & .STEPPED then 0 else p.digits;
                render := join("%.", tprint("%", digits), "f ", replace(p.unit, "%", "%%",, temp),, temp);
                print_to_builder(*b, " ;\n        units:unit [ a units:Unit ; rdfs:label % ; units:symbol % ; units:render % ]", ttl_string(p.unit), ttl_string(p.unit), ttl_string(render));
            }
        }
        append(*b, "\n    ]");
    }
    append(*b, " .\n");

    if LV2_UI_CLASS {
        print_to_builder(*b, "\n<%>\n    a ui:% ;\n", ttl_iri(lv2_ui_uri(info)), LV2_UI_CLASS);
        append(*b, "    lv2:requiredFeature ui:idleInterface ;\n");
        append(*b, "    lv2:optionalFeature ui:parent, ui:resize, ui:touch, opts:options, urid:map ;\n");
        append(*b, "    opts:supportedOption ui:scaleFactor ;\n");
        append(*b, "    lv2:extensionData ui:idleInterface ;\n");
        append(*b, "    ui:portNotification");
        for port: ports {
            if port.kind != .PARAM_IN && port.kind != .PARAM_OUT continue;
            print_to_builder(*b, "%\n        [ ui:plugin <%> ; lv2:symbol \"%\" ; ui:protocol ui:floatProtocol ]", ifx it_index == first_param_port(ports) then "" else " ,", uri, port.symbol);
        }
        append(*b, " .\n");
    }
    for preset: presets {
        print_to_builder(*b, "\n<%>\n    a pset:Preset ;\n    lv2:appliesTo <%> ;\n    rdfs:label %", lv2_preset_uri(info, preset), uri, ttl_string(preset.name));
        first := true;
        for port: ports {
            if port.kind != .PARAM_IN || !preset_sets(params[port.param]) continue;
            append(*b, ifx first then " ;\n    lv2:port " else " ,\n        ");
            first = false;
            print_to_builder(*b, "[ lv2:symbol \"%\" ; pset:value % ]", port.symbol, ttl_number(preset_value(preset, params[port.param], port.param)));
        }
        append(*b, " .\n");
    }
    return builder_to_string(*b,, temp);
}

#scope_file

first_param_port :: (ports: [] Lv2_Port) -> int {
    for ports if it.kind == .PARAM_IN || it.kind == .PARAM_OUT return it_index;
    return -1;
}

// The LV2 classes for `kind` and the CLAP feature words LV2 has a class for.
lv2_classes :: (info: Plugin_Info) -> [] string {
    result: [..] string;
    result.allocator = temp;
    array_add(*result, "lv2:Plugin");
    array_add(*result, "doap:Project");   // doap:maintainer's domain, which lv2_validate checks
    add :: (c: string) #expand { for result if it == c return; array_add(*result, c); }
    if info.kind == {
        case .INSTRUMENT;  add("lv2:InstrumentPlugin");
        case .NOTE_EFFECT; add("lv2:MIDIPlugin");
        case .ANALYZER;    add("lv2:AnalyserPlugin");
    }
    for info.features {
        if it == {
            case "utility";       add("lv2:UtilityPlugin");
            case "analyzer";      add("lv2:AnalyserPlugin");
            case "synthesizer";   add("lv2:InstrumentPlugin");
            case "instrument";    add("lv2:InstrumentPlugin");
            case "filter";        add("lv2:FilterPlugin");
            case "equalizer";     add("lv2:EQPlugin");
            case "phaser";        add("lv2:PhaserPlugin");
            case "flanger";       add("lv2:FlangerPlugin");
            case "chorus";        add("lv2:ChorusPlugin");
            case "delay";         add("lv2:DelayPlugin");
            case "reverb";        add("lv2:ReverbPlugin");
            case "distortion";    add("lv2:DistortionPlugin");
            case "compressor";    add("lv2:CompressorPlugin");
            case "expander";      add("lv2:ExpanderPlugin");
            case "gate";          add("lv2:GatePlugin");
            case "limiter";       add("lv2:LimiterPlugin");
            case "pitch-shifter"; add("lv2:PitchPlugin");
            case "mixing";        add("lv2:MixerPlugin");
            case "tremolo";       add("lv2:ModulatorPlugin");
        }
    }
    return result;
}

// The units LV2 names; others become a units:Unit of their own.
lv2_unit :: (unit: string) -> string {
    if unit == {
        case "dB";  return "units:db";
        case "Hz";  return "units:hz";
        case "kHz"; return "units:khz";
        case "ms";  return "units:ms";
        case "s";   return "units:s";
        case "%";   return "units:pc";
        case "bpm"; return "units:bpm";
        case "cents"; return "units:cent";
        case "semitones"; return "units:semitone12TET";
    }
    return "";
}

// A number Turtle reads as a decimal, to 9 significant digits, which is what a float needs to read back as the same
// float (a fixed 9 places after the point lost 0.00012345678): always with a point, never in exponent form unless it's
// tiny or huge.
ttl_number :: (v: float64) -> string {
    if !(v == v) return "0.0";
    a := ifx v < 0 then -v else v;
    if a != 0 && (a < 1.0e-6 || a >= 1.0e15) return trim(tprint("%", formatFloat(v, mode = .SCIENTIFIC, trailing_width = 8)));
    // The power of ten of the first digit, so 9 digits in all are written. Next to a power of ten it may come out one
    // lower, which only writes a tenth digit.
    e := 0;
    if a >= 1 {
        p := 10.0;
        while a >= p { p *= 10; e += 1; }
    } else if a > 0 {
        p := 1.0;
        while p > a { p /= 10; e -= 1; }
    }
    text := trim(tprint("%", formatFloat(v, trailing_width = max(8 - e, 1), zero_removal = .NO)));
    if contains(text, ".") {
        while text.count > 1 && text[text.count - 1] == #char "0" text.count -= 1;
        if text[text.count - 1] == #char "." text = join(text, "0",, temp);
    } else {
        text = join(text, ".0",, temp);
    }
    if text == "-0.0" text = "0.0";
    return text;
}

ttl_string :: (s: string) -> string {
    b: String_Builder;
    b.allocator = temp;
    append(*b, "\"");
    for c: cast([] u8) s {
        if c == #char "\"" append(*b, "\\\"");
        else if c == #char "\\" append(*b, "\\\\");
        else if c == #char "\n" append(*b, "\\n");
        else if c == #char "\r" append(*b, "\\r");
        else if c == #char "\t" append(*b, "\\t");
        else append(*b, c);
    }
    append(*b, "\"");
    return builder_to_string(*b,, temp);
}

// A relative IRI for a file name in the bundle: what IRIs can't hold, percent-encoded.
ttl_iri_path :: (name: string) -> string { return ttl_iri(name); }

#scope_export

// Writes manifest.ttl and `<name>.ttl` into `folder`, for a bundle holding the library `binary`.
write_lv2_ttl :: (folder: string, info: Plugin_Info, params: [] Param_Info, has_latency: bool, binary: string, name: string, presets: [] Preset_Info = .[]) -> bool {
    File :: #import "File";
    data_file := tprint("%.ttl", name);
    if !File.write_entire_file(tprint("%/manifest.ttl", folder), lv2_manifest_ttl(info, binary, data_file, presets)) return false;
    return File.write_entire_file(tprint("%/%", folder, data_file), lv2_plugin_ttl(info, params, has_latency, presets));
}

// `s` as the inside of an IRI: what an IRIREF can't hold (controls, space, <>"{}|^`\), percent-encoded. Temporary text.
ttl_iri :: (s: string) -> string {
    b: String_Builder;
    b.allocator = temp;
    for c: cast([] u8) s {
        if c <= 0x20 || c == #char "<" || c == #char ">" || c == #char "\"" || c == #char "{" || c == #char "}" || c == #char "|" || c == #char "^" || c == #char "`" || c == #char "\\" {
            append(*b, "%");
            print_to_builder(*b, "%", formatInt(c, base = 16, minimum_digits = 2));
        } else {
            append(*b, c);
        }
    }
    return builder_to_string(*b,, temp);
}

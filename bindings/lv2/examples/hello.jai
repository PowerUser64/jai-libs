// An LV2 plugin written in Jai, run the way a host runs one: through its descriptor only.
//
// A real plugin is a shared library exporting `lv2_descriptor`, beside Turtle files that tell hosts its ports; see
// libs/audio-plugin, which writes both. Here the plugin is an amplifier with three ports (gain, input, output), and
// the "host" is main, in the same program, which also feeds it a MIDI sequence to show the atom helpers.
//
//   jaic examples/hello.jai -import_dir .. -exe examples/hello.bin && examples/hello.bin
#import "Basic";
#import "lv2";

URI :: "urn:jai-libs:lv2:hello-amp";

Amp :: struct {
    gain: *float32;
    input: *float32;
    output: *float32;
}

descriptor := Lv2.Descriptor.{
    URI = URI.data,
    instantiate = (d: *Lv2.Descriptor, rate: float64, bundle: *u8, features: **Lv2.Feature) -> Lv2.Handle #c_call {
        push_context,defer_pop;
        return New(Amp);
    },
    connect_port = (h: Lv2.Handle, port: u32, data: *void) #c_call {
        amp := cast(*Amp) h;
        if port == {
            case 0; amp.gain = data;
            case 1; amp.input = data;
            case 2; amp.output = data;
        }
    },
    run = (h: Lv2.Handle, frames: u32) #c_call {
        amp := cast(*Amp) h;
        for 0..frames - 1 amp.output[it] = amp.input[it] * amp.gain.*;
    },
    cleanup = (h: Lv2.Handle) #c_call {
        push_context,defer_pop;
        free(h);
    },
    extension_data = (uri: *u8) -> *void #c_call { return null; },
};

// What the library would export.
lv2_descriptor :: (index: u32) -> *Lv2.Descriptor #c_call {
    return ifx index == 0 then *descriptor else null;
}

main :: () {
    // The host side.
    d := lv2_descriptor(0);
    assert(to_string(d.URI) == URI && lv2_descriptor(1) == null);
    features := (*Lv2.Feature).[null];
    h := d.instantiate(d, 48000, "".data, features.data);
    gain: float32 = 0.5;
    input := float32.[1, 2, 3, 4];
    output: [4] float32;
    d.connect_port(h, 0, *gain);
    d.connect_port(h, 1, input.data);
    d.connect_port(h, 2, output.data);
    if d.activate d.activate(h);
    d.run(h, 4);
    d.cleanup(h);
    print("% at gain % is %\n", input, gain, output);
    assert(output[3] == 2);

    // A MIDI sequence, as a host puts on an atom input port: a note on at frame 10 and its note off at 20.
    MIDI_EVENT :: 7;    // what a host's URID map would give for Lv2.MIDI__MidiEvent
    buffer: [256] u8 #align 8;
    writer := begin_sequence(buffer.data, buffer.count, unit = 0);
    append_event(*writer, 10, MIDI_EVENT, u8.[0x90, 60, 100]);
    append_event(*writer, 20, MIDI_EVENT, u8.[0x80, 60, 0]);
    for event: sequence_events(writer.sequence) {
        bytes := atom_body(*event.body);
        print("frame %: % (key %)\n", event.time.frames, midi_message_type(bytes[0]), bytes[1]);
    }
}

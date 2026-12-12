// A plugin with a parameter known only at run time, for the LV2 build: its Turtle can't be written while it compiles,
// so build_plugin loads the built library and has it write the Turtle (see audio-plugin/lv2/export_lv2.jai). Output
// is the input times gain times level. tests/lv2.jai checks the bundle.
#import "Basic";
#import "audio-plugin";

Runtime :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.lv2-runtime", name = "Runtime", vendor = "jai-libs", audio_inputs = 1, audio_outputs = 1};

    gain: float = 1;    @Param(min=0,max=2)
    level: float64;     // the run-time parameter's place

    process :: (using r: *Runtime, block: *Process_Block) {
        for i: 0..block.frames - 1  block.outputs[0][i] = block.inputs[0][i] * gain * cast(float) level;
    }

    runtime_params :: () -> [] Param_Info {
        LEVEL :: #run start_of(type_info(Runtime), "level");
        runtime_list[0] = .{id = 10, name = "Level", unit = "dB", kind = .FLOAT64, offset = LEVEL, min = 0, max = 4, default_value = 0.5, flags = .AUTOMATABLE};
        return runtime_list;
    }
}

runtime_list: [1] Param_Info;

#insert #run export_plugin(Runtime, .{formats = .[.LV2]});

// Where a struct's member starts. The official compiler has no offset_of.
start_of :: (info: *Type_Info_Struct, field: string) -> int {
    for info.members if it.name == field return it.offset_in_bytes;
    assert(false, "% has no member %", info.name, field);
    return 0;
}

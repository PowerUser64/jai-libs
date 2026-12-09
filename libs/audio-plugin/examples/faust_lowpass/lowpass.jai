// A lowpass filter written in Faust (lowpass.dsp) and compiled ahead of time: the plugin links the few kilobytes of
// code Faust's LLVM backend generated, from faust/lib/, and has no Faust compiler, LLVM or JIT in it. See the README
// for how faust/ is made.
#import "Basic";
#import "audio-plugin";
#load "faust/dsp.jai";

Lowpass :: struct {
    INFO :: Plugin_Info.{
        id = "org.jai-libs.audio-plugin.faust-lowpass",
        name = "Jai Faust Lowpass",
        vendor = "jai-libs",
        version = "1.0.0",
        description = "A first-order Butterworth lowpass, written in Faust",
        url = "https://github.com/PowerUser64/jai-libs",
        features = .["filter", "stereo"],
    };

    // The same control as lowpass.dsp's hslider; the #run below checks they agree.
    cutoff: float = 1000; @Param(name=Cutoff,min=20,max=20000,unit=Hz,digits=1,scale=log)

    dsp: *void;         // FAUST_SIZE bytes of the Faust DSP's state

    activate :: (using l: *Lowpass, sample_rate: float64, max_frames: int) {
        dsp = alloc(FAUST_SIZE,, plugin_heap());   // here, not in process: the audio thread never allocates
        memset(dsp, 0, FAUST_SIZE);
        faust_class_init(cast(s32) sample_rate);
        faust_instance_constants(dsp, cast(s32) sample_rate);
        faust_instance_clear(dsp);
    }

    deactivate :: (using l: *Lowpass) {
        free(dsp,, plugin_heap());
        dsp = null;
    }

    reset :: (using l: *Lowpass) {
        if dsp faust_instance_clear(dsp);
    }

    process :: (using l: *Lowpass, block: *Process_Block) {
        // The control lives in the DSP's memory, at the offset Faust's JSON gave. Events split the block, so a new
        // cutoff takes effect at its own sample.
        (cast(*float) (cast(*u8) dsp + FAUST_CONTROLS[0].offset)).* = cutoff;
        inputs: [FAUST_INPUTS] *float;
        outputs: [FAUST_OUTPUTS] *float;
        for 0..FAUST_INPUTS - 1  inputs[it] = block.inputs[it].data;
        for 0..FAUST_OUTPUTS - 1 outputs[it] = block.outputs[it].data;
        faust_compute(dsp, cast(s32) block.frames, inputs.data, outputs.data);
    }
}

#run {
    c := FAUST_CONTROLS[0];
    p := collect_params(Lowpass)[0];
    assert(c.label == "cutoff" && p.min == c.min && p.max == c.max && p.default_value == c.init && p.unit == c.unit && p.scale == faust_scale(c),
           "faust_lowpass: the Cutoff parameter doesn't match lowpass.dsp's control: %", c);
    assert(FAUST_INPUTS == 2 && FAUST_OUTPUTS == 2, "faust_lowpass: lowpass.dsp should be stereo");
}

// The Param_Scale that a control's [scale:...] metadata means.
faust_scale :: (c: Faust_Control) -> Param_Scale {
    if c.scale == "log" return .LOG;
    if c.scale == "exp" return .EXP;
    return .LINEAR;
}

#insert #run export_plugin(Lowpass, .{formats = .[.CLAP, .VST3, .VST2, .AU, .LV2]});

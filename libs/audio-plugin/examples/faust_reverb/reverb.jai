// A stereo reverb written in Faust (reverb.dsp: re.zita_rev1_stereo and a dry/wet mix) and compiled ahead of time by
// tools/faust_aot.jai: the plugin links the code Faust's LLVM backend generated, from faust/lib/, and has no Faust
// compiler, LLVM or JIT in it. Six controls, stereo, and 2 MB of state: the delay lines, sized for up to 192 kHz.
#import "Basic";
#import "audio-plugin";
#load "faust/dsp.jai";

Reverb :: struct {
    INFO :: Plugin_Info.{
        id = "org.jai-libs.audio-plugin.faust-reverb",
        name = "Jai Faust Reverb",
        vendor = "jai-libs",
        version = "1.0.0",
        description = "A stereo feedback-delay-network reverb after zita-rev1, written in Faust",
        url = "https://github.com/PowerUser64/jai-libs",
        features = .["reverb", "stereo"],
        // The longest decay, 8 s to fall 60 dB, falls 90 dB in 12 s, after at most 0.1 s of pre-delay.
        tail_seconds = 12.1,
    };

    // The same controls as reverb.dsp's sliders, in the same order; the #run below checks they agree.
    pre_delay: float = 40;      @Param(name=Pre-delay,min=20,max=100,unit=ms,digits=0,id=1)
    low_crossover: float = 200; @Param(name=Low_crossover,min=50,max=1000,unit=Hz,digits=0,id=2,scale=log)
    low_decay: float = 3;       @Param(name=Low_decay,min=1,max=8,unit=s,digits=1,id=3)
    mid_decay: float = 2;       @Param(name=Mid_decay,min=1,max=8,unit=s,digits=1,id=4)
    hf_damping: float = 6000;   @Param(name=HF_damping,min=1500,max=23520,unit=Hz,digits=0,id=5,scale=log)
    mix: float = 25;            @Param(name=Mix,min=0,max=100,unit=%,digits=0,id=6)

    dsp: *void;                 // FAUST_SIZE bytes of the Faust DSP's state

    activate :: (using r: *Reverb, sample_rate: float64, max_frames: int) {
        dsp = alloc(FAUST_SIZE,, plugin_heap());   // here, not in process: the audio thread never allocates
        memset(dsp, 0, FAUST_SIZE);
        faust_class_init(cast(s32) sample_rate);
        faust_instance_constants(dsp, cast(s32) sample_rate);
        faust_instance_clear(dsp);
    }

    deactivate :: (using r: *Reverb) {
        free(dsp,, plugin_heap());
        dsp = null;
    }

    reset :: (using r: *Reverb) {
        if dsp faust_instance_clear(dsp);   // empties the delay lines: the tail stops
    }

    process :: (using r: *Reverb, block: *Process_Block) {
        // Each control lives in the DSP's memory, at the offset Faust's JSON gave. Events split the block, so a new
        // value takes effect at its own sample.
        values := float.[pre_delay, low_crossover, low_decay, mid_decay, hf_damping, mix];
        for c: FAUST_CONTROLS {
            control := cast(*float) (cast(*u8) dsp + c.offset);
            control.* = values[it_index];
        }
        inputs: [FAUST_INPUTS] *float;
        outputs: [FAUST_OUTPUTS] *float;
        for 0..FAUST_INPUTS - 1  inputs[it] = block.inputs[it].data;
        for 0..FAUST_OUTPUTS - 1 outputs[it] = block.outputs[it].data;
        faust_compute(dsp, cast(s32) block.frames, inputs.data, outputs.data);
    }
}

#run {
    params := collect_params(Reverb);
    assert(params.count == FAUST_CONTROLS.count, "faust_reverb: % parameters, but reverb.dsp has % controls", params.count, FAUST_CONTROLS.count);
    for c: FAUST_CONTROLS {
        p := params[it_index];
        assert(p.name == c.label && p.min == c.min && p.max == c.max && p.default_value == c.init && p.unit == c.unit && p.scale == faust_scale(c),
               "faust_reverb: parameter % (%) doesn't match reverb.dsp's control %", it_index, p.name, c);
    }
    assert(FAUST_INPUTS == 2 && FAUST_OUTPUTS == 2, "faust_reverb: reverb.dsp should be stereo");
}

// The Param_Scale that a control's [scale:...] metadata means.
faust_scale :: (c: Faust_Control) -> Param_Scale {
    if c.scale == "log" return .LOG;
    if c.scale == "exp" return .EXP;
    return .LINEAR;
}

#insert #run export_plugin(Reverb, .{formats = .[.CLAP, .VST3, .VST2, .AU, .LV2]});

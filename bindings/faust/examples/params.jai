// Walks a program's user interface, then drives it by parameter name and reads a meter back.
#import "Basic";
#import "Math";
#import "faust";

SOURCE :: #string END
    declare name "tone";
    declare author "example";
    import("stdfaust.lib");

    freq = vslider("h:oscillator/freq[unit:Hz][scale:log]", 440, 20, 8000, 1);
    gain = hslider("h:oscillator/gain[tooltip:Output level]", 0.5, 0, 1, 0.01);
    gate = button("gate");
    mode = checkbox("v:options/mute");
    octave = nentry("v:options/octave", 0, -2, 2, 1);
    meter = hbargraph("level", 0, 1);

    process = os.osc(freq * 2 ^ octave) * gain * gate * (1 - mode) <: attach(_, abs : meter);
END;

main :: () {
    dsp, error := compile_dsp(SOURCE);
    if error {
        print("compile error: %\n", error);
        exit(1);
    }
    defer close(*dsp);

    print("program:\n");
    for dsp.metadata if it.key == "name" || it.key == "author" print("  % = %\n", it.key, it.value);

    print("\ninterface:\n");
    for dsp.ui {
        if it.kind == .CLOSE_BOX continue;
        for 1..it.depth print("  ");
        if is_group(it) {
            print("[%] %\n", it.kind, it.label);
        } else {
            print("% \"%\" at %", it.kind, it.label, it.path);
            if it.kind == .VERTICAL_SLIDER || it.kind == .HORIZONTAL_SLIDER || it.kind == .NUM_ENTRY
                print(", default %, range % to % in steps of %", it.init, it.min, it.max, it.step);
            for meta: it.metadata print(", %=%", meta.key, meta.value);
            print("\n");
        }
    }

    block: [1024] float32;
    run_and_report :: (dsp: *Faust_Dsp, block: [] float32) {
        compute(dsp, .[], .[block]);
        peak: float32;
        for block peak = max(peak, abs(it));
        level, _ := get_param(dsp, "level");
        print("  peak %, meter %\n", peak, level);
    }

    print("\nsilent until the gate opens:\n");
    run_and_report(*dsp, block);

    print("gate open at 880 Hz, gain 0.5:\n");
    set_param(*dsp, "gate", 1);
    set_param(*dsp, "freq", 880);
    run_and_report(*dsp, block);

    print("gain 0.25, by the end of its path:\n");
    set_param(*dsp, "oscillator/gain", 0.25);
    run_and_report(*dsp, block);

    print("a value above the range is clamped; freq is now %:\n", ifx set_param(*dsp, "freq", 99999) then get_param(*dsp, "freq") else -1.0);
    if !set_param(*dsp, "no such control", 1) print("an unknown name returns false\n");
}

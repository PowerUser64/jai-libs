// An independent check of dsp's filter design: ITU-R BS.1770 K-weighting built with bilinear_biquad, against
// libebur128's own loudness of the same signal. Prints both and fails if they differ by more than 1e-6 LU.
// The tests (k_weighted_loudness_matches_ebur128) hold the readings this prints, so they run without the binding.
//
// From libs/dsp, with this repository's bindings beside it:
//     jaic tools/check_ebur128.jai -import_dir .. -import_dir ../../bindings -exe .build/check_ebur128 && .build/check_ebur128
#import "Basic";
#import "Math";
#import "dsp";
#import "ebur128";

#load "../tests/golden/k_weighting.jai";

main :: () {
    failed := false;
    for rate: float64.[48000, 44100] {
        x := k_weighting_test_signal(rate);
        defer array_free(x);
        summary, error := measure_loudness(x, channels = 1, sample_rate = cast(int) rate);
        if error.kind {
            print("%\n", error_text(error));
            exit(1);
        }
        ours := k_weighted_loudness(rate);
        difference := ours - summary.integrated;
        print("% Hz: libebur128 % LUFS, dsp % LUFS, difference %\n", cast(int) rate,
              formatFloat(summary.integrated, trailing_width = 15), formatFloat(ours, trailing_width = 15),
              formatFloat(difference, trailing_width = 15));
        if abs(difference) > 1.0e-6 failed = true;
    }
    if failed {
        print("FAIL: dsp's K-weighted loudness differs from libebur128's\n");
        exit(1);
    }
    print("ok\n");
}

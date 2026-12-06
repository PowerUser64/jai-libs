// Prints a few Audio Unit codes, and on macOS counts the effects the system has installed.
#import "Basic";
#import "audio-unit";
C :: #import "audio-unit/c";

main :: () {
    print("effect: %, instrument: %, float PCM: %\n", four_char_text(C.kAudioUnitType_Effect), four_char_text(C.kAudioUnitType_MusicDevice), four_char_text(C.kAudioFormatLinearPCM));
    print("an AudioStreamBasicDescription is % bytes\n", size_of(C.AudioStreamBasicDescription));
    #if OS == .MACOS {
        description := C.AudioComponentDescription.{componentType = C.kAudioUnitType_Effect};
        count := 0;
        component := C.AudioComponentFindNext(null, *description);
        while component { count += 1; component = C.AudioComponentFindNext(component, *description); }
        print("% effects are installed\n", count);
        assert(count > 0);   // macOS ships Apple's own
    }
}

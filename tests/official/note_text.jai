// Question: may a note's text hold "=", "," and "%", and does type_info give it back unchanged? (Entry 22.)
// audio-plugin reads notes like @Param(name=Gain,min=-60,max=24,unit=dB) this way (libs/audio-plugin/params.jai).
#import "Basic";

ID :: "note_text";

Knob :: struct {
    gain: float = 0; @Param(name=Gain,min=-60,max=24,unit=%)
}

EXPECTED :: "Param(name=Gain,min=-60,max=24,unit=%)";

main :: () {
    print("FAIL %: the program stopped before reporting (a later line replaces this one)\n", ID);
    info := type_info(Knob);
    seen := "(no note)";
    count := 0;
    for info.members if it.name == "gain" {
        count = it.notes.count;
        if it.notes.count seen = it.notes[0];
    }
    if count == 1 && seen == EXPECTED print("PASS %\n", ID);
    else print("FAIL %: % note(s), first is \"%\"\n", ID, count, seen);
}

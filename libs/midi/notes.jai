// Notes and velocities: note numbers to names and back, to frequencies and back with any A4, and velocity curves.
// Nothing here allocates except [note_name], which writes temporary storage.

// The note number of A4, which sets the tuning in [note_to_frequency].
MIDI_A4_KEY :: 69;

// The name of a note number, such as "C4" for 60 or "F#-1" for 6, in temporary storage. Middle C is octave 4 by
// default (scientific pitch notation); some programs call it C3, so pass `middle_c_octave = 3` to match them.
// With `flats`, black keys are named with flats: "Gb4".
//
// ```jai
// assert(note_name(60) == "C4");
// assert(note_name(61, flats = true) == "Db4");
// assert(note_name(0) == "C-1");
// ```
note_name :: (key: int, flats := false, middle_c_octave := 4) -> string {
    SHARPS :: string.["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"];
    FLATS :: string.["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"];
    pitch_class := ((key % 12) + 12) % 12;
    octave := (key - pitch_class) / 12 + middle_c_octave - 5;
    return tprint("%1%2", ifx flats then FLATS[pitch_class] else SHARPS[pitch_class], octave);
}

// The note number of a name such as "C4", "c#4", "Bb-1" or "E#3", with any number of sharps (#) or flats (b), and
// false if it isn't a note name or lands outside 0 to 127. Middle C is octave `middle_c_octave`, as in [note_name].
//
// ```jai
// key, ok := parse_note_name("A4");
// assert(ok && key == 69);
// ```
parse_note_name :: (name: string, middle_c_octave := 4) -> key: int, ok: bool {
    if !name.count return 0, false;
    letter := name[0];
    if letter >= #char "a" && letter <= #char "g" letter -= #char "a" - #char "A";
    STEPS :: int.[9, 11, 0, 2, 4, 5, 7]; // A B C D E F G
    if letter < #char "A" || letter > #char "G" return 0, false;
    pitch := STEPS[letter - #char "A"];
    i := 1;
    while i < name.count && (name[i] == #char "#" || name[i] == #char "b") {
        pitch += ifx name[i] == #char "#" then 1 else -1;
        i += 1;
    }
    negative := false;
    if i < name.count && name[i] == #char "-" {
        negative = true;
        i += 1;
    }
    if i >= name.count return 0, false;
    octave := 0;
    while i < name.count {
        c := name[i];
        if c < #char "0" || c > #char "9" return 0, false;
        octave = octave * 10 + (c - #char "0");
        if octave > 20 return 0, false;
        i += 1;
    }
    if negative octave = -octave;
    key := (octave - middle_c_octave + 5) * 12 + pitch;
    if key < 0 || key > 127 return 0, false;
    return key, true;
}

// The frequency in hertz of a note number in twelve-tone equal temperament, with A4 (note 69) at `a4` hertz. The
// note may have a fraction, as after a pitch bend: 69.5 is a quarter tone above A4.
//
// ```jai
// assert(note_to_frequency(69) == 440);
// assert(note_to_frequency(60) > 261.6255653 && note_to_frequency(60) < 261.6255654);
// ```
note_to_frequency :: (key: float64, a4: float64 = 440) -> float64 {
    TWO: float64 : 2;
    return a4 * pow(TWO, (key - MIDI_A4_KEY) / 12.0);
} @UseResult

// The note number, with its fraction, of a frequency in hertz: the inverse of [note_to_frequency].
frequency_to_note :: (hertz: float64, a4: float64 = 440) -> float64 {
    TWO: float64 : 2;
    return MIDI_A4_KEY + 12.0 * log(hertz / a4) / log(TWO);
} @UseResult

// How a velocity curve bends velocities: out = minimum + (maximum - minimum) * ((in - 1) / 126) ^ exponent, for
// velocities above 0, so 1 maps to `minimum` and 127 to `maximum`, and the default curve changes nothing. An exponent below 1 makes a soft touch louder, above 1 makes it quieter. Velocity 0 stays 0, since it
// means Note Off.
Velocity_Curve :: struct {
    exponent: float64 = 1;
    minimum: u8 = 1;
    maximum: u8 = 127;
}

// Applies a velocity curve to a MIDI 1.0 velocity, 0 to 127.
//
// ```jai
// curve := Velocity_Curve.{ exponent = 2 };
// assert(apply_velocity_curve(curve, 127) == 127);
// assert(apply_velocity_curve(curve, 64) == 33);
// assert(apply_velocity_curve(curve, 0) == 0);
// ```
apply_velocity_curve :: (curve: Velocity_Curve, velocity: int) -> u8 {
    if velocity <= 0 return 0;
    x := cast(float64) (min(velocity, 127) - 1) / 126.0;
    lo := cast(float64) curve.minimum;
    hi := cast(float64) curve.maximum;
    return cast(u8) clamp(cast(int) floor(lo + (hi - lo) * pow(x, curve.exponent) + 0.5), 1, 127);
} @UseResult

// The gain, 0 to 1, of a MIDI 1.0 velocity over a dynamic range in decibels: 127 is 0 dB, 1 is -range_db, and 0 is
// silence. The steps between are even in decibels.
velocity_to_gain :: (velocity: int, range_db: float64 = 48) -> float64 {
    if velocity <= 0 return 0;
    v := cast(float64) min(velocity, 127);
    db := -range_db * (127.0 - v) / 126.0;
    TEN: float64 : 10;
    return pow(TEN, db / 20.0);
} @UseResult

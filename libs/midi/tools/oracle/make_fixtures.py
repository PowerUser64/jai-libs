"""Maintainer-only: writes the Standard MIDI File fixtures in tests/fixtures/ with mido, an independent MIDI library,
and the events and times mido reads back from them, as tests/fixtures/expected.jai. Consumers and CI never run this.

    uv venv /path/to/scratch/venv && VIRTUAL_ENV=/path/to/scratch/venv uv pip install mido==1.3.3
    /path/to/scratch/venv/bin/python tools/oracle/make_fixtures.py

mido (MIT) writes running status, as this library does by default. Times in seconds
come from mido's own tempo handling: iterating a MidiFile for formats 0 and 1, and mido.tick2second over each track's
own tempo changes for format 2.
"""
import os
import mido

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "..", "tests", "fixtures")


def track(*messages):
    t = mido.MidiTrack()
    t.extend(messages)
    return t


def m(kind, time=0, **fields):
    return mido.Message(kind, time=time, **fields)


def meta(kind, time=0, **fields):
    return mido.MetaMessage(kind, time=time, **fields)


def format0():
    f = mido.MidiFile(type=0, ticks_per_beat=96)
    f.tracks.append(track(
        meta("track_name", name="Format 0"),
        meta("time_signature", numerator=4, denominator=4, clocks_per_click=24, notated_32nd_notes_per_beat=8),
        meta("set_tempo", tempo=500000),
        m("program_change", channel=0, program=5),
        m("program_change", channel=1, program=46),
        m("note_on", channel=0, note=60, velocity=100),
        m("note_on", channel=1, note=67, velocity=80, time=48),
        meta("marker", text="middle", time=48),
        m("control_change", channel=0, control=7, value=90),
        m("pitchwheel", channel=1, pitch=-8192, time=24),
        m("pitchwheel", channel=1, pitch=8191, time=24),
        m("note_off", channel=0, note=60, velocity=64),
        m("note_on", channel=1, note=67, velocity=0, time=96),
        meta("end_of_track"),
    ))
    return f


def format1():
    f = mido.MidiFile(type=1, ticks_per_beat=480)
    f.tracks.append(track(
        meta("track_name", name="Tempo map"),
        meta("time_signature", numerator=3, denominator=4, clocks_per_click=24, notated_32nd_notes_per_beat=8),
        meta("key_signature", key="Bb"),
        meta("set_tempo", tempo=500000),
        meta("set_tempo", tempo=666667, time=960),      # 90 bpm from beat 2
        meta("set_tempo", tempo=400000, time=960),      # 150 bpm from beat 4
        meta("end_of_track", time=1920),
    ))
    f.tracks.append(track(
        meta("track_name", name="Lead"),
        meta("instrument_name", name="Flute"),
        m("program_change", channel=2, program=73),
        m("sysex", data=[0x7E, 0x7F, 0x09, 0x01]),     # GM System On
        m("note_on", channel=2, note=72, velocity=110),
        m("aftertouch", channel=2, value=40, time=240),
        m("polytouch", channel=2, note=72, value=55, time=240),
        m("note_off", channel=2, note=72, velocity=0, time=480),
        meta("lyrics", text="la", time=0),
        m("note_on", channel=2, note=74, velocity=90),
        m("control_change", channel=2, control=64, value=127, time=960),
        m("note_off", channel=2, note=74, velocity=64, time=960),
        m("control_change", channel=2, control=64, value=0),
        meta("end_of_track"),
    ))
    f.tracks.append(track(
        meta("track_name", name="Bass"),
        m("note_on", channel=3, note=36, velocity=100, time=1440),
        m("note_off", channel=3, note=36, velocity=64, time=1440),
        meta("end_of_track", time=480),
    ))
    return f


def format2():
    f = mido.MidiFile(type=2, ticks_per_beat=192)
    f.tracks.append(track(
        meta("sequence_number", number=1),
        meta("set_tempo", tempo=600000),
        m("note_on", channel=9, note=36, velocity=127),
        m("note_off", channel=9, note=36, velocity=64, time=192),
        meta("set_tempo", tempo=300000),
        m("note_on", channel=9, note=38, velocity=100, time=192),
        m("note_off", channel=9, note=38, velocity=64, time=192),
        meta("end_of_track"),
    ))
    f.tracks.append(track(
        meta("sequence_number", number=2),
        meta("set_tempo", tempo=1000000),
        m("note_on", channel=9, note=42, velocity=90, time=96),
        m("note_off", channel=9, note=42, velocity=64, time=96),
        meta("end_of_track", time=192),
    ))
    return f


KEYS = {v: k for k, v in mido.midifiles.meta._key_signature_decode.items()}


def describe(msg):
    """One line per event, in the same form the Jai test prints its own events."""
    t = msg.type
    if t in ("note_on", "note_off"):
        return f"{t} {msg.channel} {msg.note} {msg.velocity}"
    if t == "control_change":
        return f"control_change {msg.channel} {msg.control} {msg.value}"
    if t == "program_change":
        return f"program_change {msg.channel} {msg.program}"
    if t == "pitchwheel":
        return f"pitch_bend {msg.channel} {msg.pitch}"
    if t == "aftertouch":
        return f"channel_pressure {msg.channel} {msg.value}"
    if t == "polytouch":
        return f"poly_pressure {msg.channel} {msg.note} {msg.value}"
    if t == "sysex":
        return "sysex " + " ".join(f"{b:02x}" for b in msg.data)
    if t == "set_tempo":
        return f"tempo {msg.tempo}"
    if t == "time_signature":
        return f"time_signature {msg.numerator} {msg.denominator} {msg.clocks_per_click} {msg.notated_32nd_notes_per_beat}"
    if t == "key_signature":
        sharps, minor = KEYS[msg.key]
        return f"key_signature {sharps} {minor}"
    if t == "sequence_number":
        return f"sequence_number {msg.number}"
    if t == "marker":
        return f"marker {msg.text}"
    if t in ("track_name", "instrument_name"):
        return f"{t} {msg.name}"
    if t == "lyrics":
        return f"lyric {msg.text}"
    if t == "end_of_track":
        return "end_of_track"
    raise ValueError(t)


def jai_string(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def expected(name, f):
    # Read the file back with mido, as the test reads it with this library.
    f = mido.MidiFile(os.path.join(OUT, name))
    rows = []
    if f.type in (0, 1):
        # mido's merged iteration gives each event's delta in seconds, following every track's tempo changes.
        merged = mido.merge_tracks(f.tracks)
        seconds = 0.0
        tick = 0
        tempo = 500000
        timed = []
        for msg in merged:
            seconds += mido.tick2second(msg.time, f.ticks_per_beat, tempo)
            tick += msg.time
            if msg.type == "set_tempo":
                tempo = msg.tempo
            timed.append((tick, seconds, tempo))
        # Attach times to per-track events by their tick: equal ticks have equal times. mido's merge leaves out
        # End of Track events, so one at a tick with no merged event is timed from the last merged event before it.
        time_at = {tick: s for tick, s, _ in timed}

        def time_of(tick):
            if tick in time_at:
                return time_at[tick]
            before = [row for row in timed if row[0] <= tick][-1]
            return before[1] + mido.tick2second(tick - before[0], f.ticks_per_beat, before[2])
    for index, t in enumerate(f.tracks):
        tick = 0
        tempo = 500000
        seconds = 0.0
        for msg in t:
            if f.type == 2:
                seconds += mido.tick2second(msg.time, f.ticks_per_beat, tempo)
            tick += msg.time
            if f.type == 2 and msg.type == "set_tempo":
                tempo = msg.tempo
            s = seconds if f.type == 2 else time_of(tick)
            rows.append(f"        .{{{index}, {tick}, {s!r}, {jai_string(describe(msg))}}},")
    head = (f"    .{{file = {jai_string(name)}, format = {f.type}, ticks_per_quarter = {f.ticks_per_beat}, "
            f"tracks = {len(f.tracks)}, length_seconds = {f.length if f.type != 2 else 0.0!r}, events = Fixture_Event.[")
    return "\n".join([head] + rows + ["    ]},"])


def main():
    os.makedirs(OUT, exist_ok=True)
    files = {"format0.mid": format0(), "format1.mid": format1(), "format2.mid": format2()}
    for name, f in files.items():
        f.save(os.path.join(OUT, name))
    blocks = [expected(name, f) for name, f in files.items()]
    text = [
        "// Written by tools/oracle/make_fixtures.py with mido " + __import__("importlib.metadata").metadata.version("mido") + ": don't edit.",
        "// Each fixture's events as mido reads them, per track, with the tick and the time in seconds mido gives.",
        "",
        "Fixture_Event :: struct { track: int; tick: int; seconds: float64; text: string; }",
        "Fixture :: struct { file: string; format: int; ticks_per_quarter: int; tracks: int; length_seconds: float64; events: [] Fixture_Event; }",
        "",
        "FIXTURES :: Fixture.[",
    ] + blocks + ["];", ""]
    with open(os.path.join(OUT, "expected.jai"), "w") as out:
        out.write("\n".join(text))


if __name__ == "__main__":
    main()

"""Maintainer-only: reads a Standard MIDI File this library wrote with mido, an independent reader, and prints what
mido sees, so the writer is checked by a second implementation. For example:

    jaic examples/write_melody.jai -import_dir .. -exe .build/write_melody && .build/write_melody
    /path/to/scratch/venv/bin/python -I tools/oracle/check_written.py .build/melody.mid
"""
import sys
import mido

f = mido.MidiFile(sys.argv[1])
print(f"format {f.type}, {f.ticks_per_beat} ticks per quarter, {len(f.tracks)} tracks, {f.length:.6f} s")
for index, track in enumerate(f.tracks):
    notes = sum(1 for m in track if m.type == "note_on" and m.velocity > 0)
    print(f"track {index}: {len(track)} events, {notes} notes")

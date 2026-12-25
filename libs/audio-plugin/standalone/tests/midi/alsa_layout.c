// Prints snd_seq_event_t's layout and the constants the Jai side uses, from alsa-lib's own headers, and makes
// fixtures: MIDI bytes encoded into snd_seq_event_t by alsa-lib's snd_midi_event_encode_byte, dumped as raw bytes.
#include <stdio.h>
#include <stddef.h>
#include <string.h>
#include <alsa/asoundlib.h>

static void dump(const char *name, const unsigned char *midi, int n, int bufsize) {
    snd_midi_event_t *enc;
    snd_midi_event_new(bufsize, &enc);
    printf("FIXTURE %s bufsize=%d midi=", name, bufsize);
    for (int i = 0; i < n; i++) printf("%02X", midi[i]);
    printf("\n");
    for (int i = 0; i < n; i++) {
        snd_seq_event_t ev;
        memset(&ev, 0, sizeof ev);
        int r = snd_midi_event_encode_byte(enc, midi[i], &ev);
        if (r == 1) {
            printf("EVENT ");
            for (size_t k = 0; k < sizeof ev; k++) printf("%02X", ((unsigned char *)&ev)[k]);
            if (snd_seq_ev_is_variable(&ev)) {
                printf(" EXT ");
                for (unsigned k = 0; k < ev.data.ext.len; k++) printf("%02X", ((unsigned char *)ev.data.ext.ptr)[k]);
            }
            printf("\n");
        }
    }
    snd_midi_event_free(enc);
}

int main(void) {
    printf("sizeof snd_seq_event_t %zu\n", sizeof(snd_seq_event_t));
    printf("offset type %zu flags %zu tag %zu queue %zu time %zu source %zu dest %zu data %zu\n",
        offsetof(snd_seq_event_t, type), offsetof(snd_seq_event_t, flags), offsetof(snd_seq_event_t, tag),
        offsetof(snd_seq_event_t, queue), offsetof(snd_seq_event_t, time), offsetof(snd_seq_event_t, source),
        offsetof(snd_seq_event_t, dest), offsetof(snd_seq_event_t, data));
    printf("note: channel %zu note %zu velocity %zu off_velocity %zu duration %zu size %zu\n",
        offsetof(snd_seq_ev_note_t, channel), offsetof(snd_seq_ev_note_t, note), offsetof(snd_seq_ev_note_t, velocity),
        offsetof(snd_seq_ev_note_t, off_velocity), offsetof(snd_seq_ev_note_t, duration), sizeof(snd_seq_ev_note_t));
    printf("ctrl: channel %zu param %zu value %zu size %zu\n", offsetof(snd_seq_ev_ctrl_t, channel),
        offsetof(snd_seq_ev_ctrl_t, param), offsetof(snd_seq_ev_ctrl_t, value), sizeof(snd_seq_ev_ctrl_t));
    printf("ext: len %zu ptr %zu size %zu\n", offsetof(snd_seq_ev_ext_t, len), offsetof(snd_seq_ev_ext_t, ptr), sizeof(snd_seq_ev_ext_t));
    printf("addr: client %zu port %zu size %zu\n", offsetof(snd_seq_addr_t, client), offsetof(snd_seq_addr_t, port), sizeof(snd_seq_addr_t));
    printf("connect: sender %zu dest %zu size %zu\n", offsetof(snd_seq_connect_t, sender), offsetof(snd_seq_connect_t, dest), sizeof(snd_seq_connect_t));
    printf("types NOTEON %d NOTEOFF %d KEYPRESS %d CONTROLLER %d PGMCHANGE %d CHANPRESS %d PITCHBEND %d CONTROL14 %d NONREGPARAM %d REGPARAM %d\n",
        SND_SEQ_EVENT_NOTEON, SND_SEQ_EVENT_NOTEOFF, SND_SEQ_EVENT_KEYPRESS, SND_SEQ_EVENT_CONTROLLER, SND_SEQ_EVENT_PGMCHANGE,
        SND_SEQ_EVENT_CHANPRESS, SND_SEQ_EVENT_PITCHBEND, SND_SEQ_EVENT_CONTROL14, SND_SEQ_EVENT_NONREGPARAM, SND_SEQ_EVENT_REGPARAM);
    printf("types SONGPOS %d SONGSEL %d QFRAME %d START %d CONTINUE %d STOP %d CLOCK %d TUNE_REQUEST %d RESET %d SENSING %d SYSEX %d\n",
        SND_SEQ_EVENT_SONGPOS, SND_SEQ_EVENT_SONGSEL, SND_SEQ_EVENT_QFRAME, SND_SEQ_EVENT_START, SND_SEQ_EVENT_CONTINUE,
        SND_SEQ_EVENT_STOP, SND_SEQ_EVENT_CLOCK, SND_SEQ_EVENT_TUNE_REQUEST, SND_SEQ_EVENT_RESET, SND_SEQ_EVENT_SENSING, SND_SEQ_EVENT_SYSEX);
    printf("types CLIENT_START %d CLIENT_EXIT %d CLIENT_CHANGE %d PORT_START %d PORT_EXIT %d PORT_CHANGE %d\n",
        SND_SEQ_EVENT_CLIENT_START, SND_SEQ_EVENT_CLIENT_EXIT, SND_SEQ_EVENT_CLIENT_CHANGE, SND_SEQ_EVENT_PORT_START, SND_SEQ_EVENT_PORT_EXIT, SND_SEQ_EVENT_PORT_CHANGE);
    printf("flags LENGTH_MASK %d LENGTH_VARIABLE %d\n", SND_SEQ_EVENT_LENGTH_MASK, SND_SEQ_EVENT_LENGTH_VARIABLE);
    printf("open DUPLEX %d INPUT %d NONBLOCK %d\n", SND_SEQ_OPEN_DUPLEX, SND_SEQ_OPEN_INPUT, SND_SEQ_NONBLOCK);
    printf("caps READ %d WRITE %d SUBS_READ %d SUBS_WRITE %d NO_EXPORT %d\n", SND_SEQ_PORT_CAP_READ, SND_SEQ_PORT_CAP_WRITE,
        SND_SEQ_PORT_CAP_SUBS_READ, SND_SEQ_PORT_CAP_SUBS_WRITE, SND_SEQ_PORT_CAP_NO_EXPORT);
    printf("ptype MIDI_GENERIC %d APPLICATION %d\n", SND_SEQ_PORT_TYPE_MIDI_GENERIC, SND_SEQ_PORT_TYPE_APPLICATION);
    printf("system CLIENT %d ANNOUNCE %d\n", SND_SEQ_CLIENT_SYSTEM, SND_SEQ_PORT_SYSTEM_ANNOUNCE);
    printf("POLLIN %d EAGAIN %d ENOSPC %d\n", POLLIN, EAGAIN, ENOSPC);

    // Channel messages with running status and a clock inside a note on.
    unsigned char a[] = {0x90, 60, 100, 62, 101, 0x80, 60, 0, 0xB1, 7, 90, 0xC2, 5, 0xD3, 44, 0xE4, 0x00, 0x40, 0xA5, 61, 33, 0x90, 0xF8, 64, 0xF8, 99, 0xFA, 0xFC, 0xFE, 0xFF};
    dump("channel", a, sizeof a, 256);
    // System common.
    unsigned char b[] = {0xF2, 0x10, 0x20, 0xF3, 7, 0xF1, 0x35, 0xF6};
    dump("common", b, sizeof b, 256);
    // A SysEx of 40 bytes with a small encoder buffer: alsa-lib splits it into chunks.
    unsigned char c[42];
    c[0] = 0xF0; for (int i = 1; i <= 40; i++) c[i] = (unsigned char)(i & 0x7f); c[41] = 0xF7;
    dump("sysex_split", c, sizeof c, 16);
    unsigned char d[] = {0xF0, 0x7E, 0x7F, 0x06, 0x01, 0xF7, 0x91, 70, 80};
    dump("sysex_small", d, sizeof d, 256);
    unsigned char e[] = {0xF0, 0x01, 0x02, 0xF8, 0x03, 0x04, 0xF7};
    dump("sysex_clock", e, sizeof e, 256);
    unsigned char f[302];
    f[0] = 0xF0; for (int i = 1; i <= 300; i++) f[i] = (unsigned char)(i % 100); f[301] = 0xF7;
    dump("sysex_300", f, sizeof f, 256);
    return 0;
}

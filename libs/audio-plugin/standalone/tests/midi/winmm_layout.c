// WinMM MIDI input structures and constants, from mingw-w64 headers, checked at compile time for x64. mmsystem.h packs them to 1 byte (pshpack1.h), so MIDIHDR.lpNext sits at 28.
#include <windows.h>
#include <mmeapi.h>
#include <stddef.h>
#define CHECK(x) _Static_assert(x, #x)
CHECK(sizeof(MIDIINCAPSW) == 76);
CHECK(offsetof(MIDIINCAPSW, wMid) == 0);
CHECK(offsetof(MIDIINCAPSW, wPid) == 2);
CHECK(offsetof(MIDIINCAPSW, vDriverVersion) == 4);
CHECK(offsetof(MIDIINCAPSW, szPname) == 8);
CHECK(sizeof(((MIDIINCAPSW *)0)->szPname) == 64);
CHECK(offsetof(MIDIINCAPSW, dwSupport) == 72);
CHECK(sizeof(MIDIHDR) == 112);
CHECK(offsetof(MIDIHDR, lpData) == 0);
CHECK(offsetof(MIDIHDR, dwBufferLength) == 8);
CHECK(offsetof(MIDIHDR, dwBytesRecorded) == 12);
CHECK(offsetof(MIDIHDR, dwUser) == 16);
CHECK(offsetof(MIDIHDR, dwFlags) == 24);
CHECK(offsetof(MIDIHDR, lpNext) == 28);
CHECK(offsetof(MIDIHDR, reserved) == 36);
CHECK(offsetof(MIDIHDR, dwOffset) == 44);
CHECK(offsetof(MIDIHDR, dwReserved) == 48);
CHECK(sizeof(HMIDIIN) == 8);
CHECK(MIM_OPEN == 0x3C1); CHECK(MIM_CLOSE == 0x3C2); CHECK(MIM_DATA == 0x3C3); CHECK(MIM_LONGDATA == 0x3C4);
CHECK(MIM_ERROR == 0x3C5); CHECK(MIM_LONGERROR == 0x3C6); CHECK(MIM_MOREDATA == 0x3CC);
CHECK(CALLBACK_FUNCTION == 0x30000); CHECK(MIDI_IO_STATUS == 0x20);
CHECK(MMSYSERR_NOERROR == 0); CHECK(MIDIERR_STILLPLAYING == 65);
CHECK(MHDR_DONE == 1); CHECK(MHDR_PREPARED == 2); CHECK(MHDR_INQUEUE == 4);
CHECK(MAXPNAMELEN == 32);

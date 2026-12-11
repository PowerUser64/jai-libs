// audio-plugin and the stdlib's Extensions/Http, both imported plainly: a plain Event and Event_Kind must be Http's.
#import "audio-plugin";
#import "Extensions/Http";

#assert !#exists(Note);

check_http :: () -> bool {
    event: Event;
    event.kind = .BODY;             // a member only Http's Event_Kind has
    kind: Event_Kind = .NEED_MORE;
    plugin: Plugin_Event;
    plugin.kind = .NOTE_OFF;
    return event.kind == .BODY && event.data.count == 0 && kind == .NEED_MORE && plugin.kind == Plugin_Event_Kind.NOTE_OFF;
}

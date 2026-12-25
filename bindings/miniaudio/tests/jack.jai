// miniaudio's JACK backend, on Linux, with both servers that people have: JACK's own (jackd2) with its dummy driver, and PipeWire's. Each test
// starts a server for itself, without hardware, so nothing can be heard.
//
// Skipped unless tests/virtual/run.sh started this, and where the JACK library or its server isn't installed. CI runs it with each of the two.
// Which server it is depends on which libjack loads, as each library speaks only with its own. With PipeWire's beside JACK's, LD_LIBRARY_PATH chooses.
//
// The sound card is a JACK client in here, whose ports say that they're physical. miniaudio connects to it as to a real one. It keeps what's
// played, and gives a signal to record. JACK carries floats and all clients run on one clock, so without a conversion each sample
// has to arrive exactly as it was.
//
// No desktop's server is ever touched: a server here has a name or a folder that's made for it, the environment names that one alone, and
// nothing may start another. See `start_server`.
#import "Atomics";
#import "Basic";
#import "File";
#import "File_Utilities";
#import "Math";
#import "Process";
#import "Thread";
#import "Extensions/Environment";
#import "Extensions/Testing";
#import "miniaudio";
Raw :: #import "miniaudio/c";

#if OS == .LINUX {

// ---- The JACK library, loaded as miniaudio loads it --------------------------------------------------------------------

Jack_Client :: #type *void;
Jack_Port   :: #type *void;

Jack :: struct {
    library: *void;
    jack_get_version_string:  () -> *u8 #c_call;
    jack_client_open:         (name: *u8, options: s32, status: *s32) -> Jack_Client #c_call; // variadic in C, with more arguments only for options that aren't used here
    jack_client_close:        (client: Jack_Client) -> s32 #c_call;
    jack_get_client_name:     (client: Jack_Client) -> *u8 #c_call;
    jack_activate:            (client: Jack_Client) -> s32 #c_call;
    jack_deactivate:          (client: Jack_Client) -> s32 #c_call;
    jack_set_process_callback: (client: Jack_Client, callback: (frames: u32, data: *void) -> s32 #c_call, data: *void) -> s32 #c_call;
    jack_port_register:       (client: Jack_Client, name: *u8, type: *u8, flags: u64, size: u64) -> Jack_Port #c_call;
    jack_port_get_buffer:     (port: Jack_Port, frames: u32) -> *void #c_call;
    jack_port_name:           (port: Jack_Port) -> *u8 #c_call;
    jack_get_ports:           (client: Jack_Client, name: *u8, type: *u8, flags: u64) -> **u8 #c_call;
    jack_connect:             (client: Jack_Client, from: *u8, to: *u8) -> s32 #c_call;
    jack_free:                (memory: *void) #c_call;
    jack_get_sample_rate:     (client: Jack_Client) -> u32 #c_call;
    jack_get_buffer_size:     (client: Jack_Client) -> u32 #c_call;
    jack_set_buffer_size:     (client: Jack_Client, frames: u32) -> s32 #c_call;
    jack_set_error_function:  (f: (text: *u8) #c_call) #c_call;
    jack_set_info_function:   (f: (text: *u8) #c_call) #c_call;
}

jack: Jack;
is_pipewire: bool;

JACK_AUDIO :: "32 bit float mono audio";
NO_START_SERVER :: 1;
IS_INPUT    :: 1;
IS_OUTPUT   :: 2;
IS_PHYSICAL :: 4;
IS_TERMINAL :: 16;

// False if there's no library. Loading it connects to nothing.
load_jack :: () -> bool {
    if jack.library return true;
    for string.["libjack.so", "libjack.so.0"] if !jack.library jack.library = Posix.dlopen(temp_c_string(it), Posix.RTLD_NOW);
    if !jack.library return false;
    info := type_info(Jack);
    for info.members if it.name != "library" {
        address := Posix.dlsym(jack.library, temp_c_string(it.name));
        assert(address != null, "libjack has no %", it.name);
        (cast(**void) (cast(*u8) *jack + it.offset_in_bytes)).* = address;
    }
    quiet :: (text: *u8) #c_call {}
    jack.jack_set_error_function(quiet);
    jack.jack_set_info_function(quiet);
    is_pipewire = Str.contains(to_string(jack.jack_get_version_string()), "PipeWire");
    return true;
}

// ---- A server ----------------------------------------------------------------------------------------------------------

Server :: struct {
    process: Process;
    running: bool;
    folder: string;
    name: string;
}

servers_made: int;

set_variable :: (name: string, value: string) { Posix.setenv(temp_c_string(name), temp_c_string(value), 1); }

// From here on, the JACK library of this process finds only a server of that name or folder. There's none yet.
point_at :: (t: *Test, s: *Server) {
    servers_made += 1;
    // The same for all servers of this process, one after another: jackd2 has room for eight names, and one that was killed keeps its own until
    // a server of that name comes.
    s.name   = copy_string(tprint("ma-%-%", virtual_secret(), Posix.getpid()));
    s.folder = copy_string(tprint("%/jack-%-%", environment_variable("MINIAUDIO_VIRTUAL"), Posix.getpid(), servers_made));
    make_directory_if_it_does_not_exist(s.folder);
    Posix.chmod(temp_c_string(s.folder), 0x1c0); // 0700
    set_variable("JACK_DEFAULT_SERVER", s.name);
    set_variable("JACK_NO_START_SERVER", "1");
    set_variable("PIPEWIRE_RUNTIME_DIR", s.folder);
    set_variable("XDG_RUNTIME_DIR", s.folder);
    set_variable("PIPEWIRE_REMOTE", tprint("%/pipewire-0", s.folder));
}

PIPEWIRE_CONFIGURATION :: #string END
context.properties = {
    core.daemon = true
    core.name = pipewire-0
    default.clock.rate = RATE
    default.clock.allowed-rates = [ RATE ]
    default.clock.quantum = BLOCK
    default.clock.min-quantum = 16
    default.clock.max-quantum = 8192
}
context.spa-libs = { support.* = support/libspa-support }
context.modules = [
    { name = libpipewire-module-protocol-native }
    { name = libpipewire-module-metadata }
    { name = libpipewire-module-spa-node-factory }
    { name = libpipewire-module-client-node }
    { name = libpipewire-module-access }
    { name = libpipewire-module-link-factory }
]
context.objects = [
    { factory = spa-node-factory
      args = { factory.name = support.node.driver node.name = Dummy-Driver node.group = pipewire.dummy priority.driver = 20000 } }
]
END

// Starts a server of this test's own. `ports`: how many of each kind the server itself has, beside those of `open_card`. Only jackd2 can have any.
start_server :: (t: *Test, rate: int, block: int, ports := 0) -> *Server {
    s := New(Server);
    point_at(t, s);
    launch(t, s, rate, block, ports);
    return s;
}

launch :: (t: *Test, s: *Server, rate: int, block: int, ports := 0) {
    log_file := tprint("%/log", s.folder);
    if is_pipewire {
        text := Str.replace(PIPEWIRE_CONFIGURATION, "RATE", tprint("%", rate),, temp);
        text = Str.replace(text, "BLOCK", tprint("%", block),, temp);
        write_entire_file(tprint("%/pipewire.conf", s.folder), text);
        // For the server alone, so that the library still finds its own configuration.
        s.running = create_process(*s.process, "/bin/sh", "-c", "PIPEWIRE_CONFIG_DIR=\"$1\" exec pipewire >\"$1/log\" 2>&1", "sh", s.folder);
    } else {
        s.running = create_process(*s.process, "/bin/sh", "-c", "log=$1; shift; exec jackd \"$@\" >\"$log\" 2>&1", "sh", log_file,
            "--name", s.name, "--no-realtime", "--no-mlock", "--sync", "-d", "dummy", "-r", tprint("%", rate), "-p", tprint("%", block),
            "-P", tprint("%", ports), "-C", tprint("%", ports));
    }
    expect(s.running, "the server didn't start");
    started := false;
    for 1..200 {
        client := jack.jack_client_open("ready", NO_START_SERVER, null);
        if client {
            started = jack.jack_get_sample_rate(client) == cast(u32) rate && jack.jack_get_buffer_size(client) == cast(u32) block;
            // A desktop's server has ports. This one has those that were asked for.
            found := ports_of(client, "", 0);
            defer array_free(found);
            if found.count != 2 * ports started = false;
            jack.jack_client_close(client);
            if started break;
        }
        sleep_milliseconds(50);
    }
    if !started {
        text, ok := read_entire_file(log_file, log_errors = false);
        fail(t, tprint("no server of % Hz in blocks of %: %", rate, block, text));
        exit(1);
    }
}

// At once, as in a crash.
kill_server :: (s: *Server) {
    if !s.running return;
    kill_process(*s.process);
    get_process_result(*s.process, 5000);
    deinit(*s.process);
    s.running = false;
}

// In an orderly way, so that jackd2 gives back its name and shared memory. Only the server that was started here, while it runs.
end_server :: (s: *Server) {
    if s.running {
        ok, result := get_process_result(*s.process, 0);
        if ok && result.type == .STILL_RUNNING {
            Posix.kill(s.process.pid, Posix.SIGTERM);
            get_process_result(*s.process, 5000);
        }
    }
    kill_server(s);
    free(s.name);
    free(s.folder);
    free(s);
}

// The names of ports that begin with `prefix`, in temporary storage. The list itself isn't.
ports_of :: (client: Jack_Client, prefix: string, flags: u64) -> [..] string {
    names: [..] string;
    list := jack.jack_get_ports(client, null, JACK_AUDIO, flags);
    if !list return names;
    for i: 0..10000 {
        if !list[i] break;
        name := to_string(list[i]);
        if Str.begins_with(name, prefix) array_add(*names, copy_string(name,, temp));
    }
    jack.jack_free(list);
    return names;
}

// ---- A sound card ------------------------------------------------------------------------------------------------------

Signal :: enum { RAMP; TONE; }

MAX_PORTS :: 6;

Card :: struct {
    client: Jack_Client;
    ins, outs: [MAX_PORTS] Jack_Port;
    in_count, out_count: int;
    signal: Signal;
    rate: float64;
    sent: s64;
    tape: [] float;     // interleaved
    heard: s64;         // frames
}

// Frame `n` of channel `c`, exactly: no two channels have a value in common, and none is 0.
STEPS :: 8000;
ramp :: (n: s64, c: int) -> float #no_context { return cast(float) (n % STEPS + 1 + 8192 * c) / 65536; }

TONES  :: float64.[500, 750, 300, 450, 600, 900];
LEVELS :: float64.[0.5, 0.25, 0.4, 0.3, 0.2, 0.1];
tone :: (n: s64, c: int, rate: float64) -> float #no_context { return cast(float) (LEVELS[c] * sin(TAU * TONES[c] * cast(float64) n / rate)); }

card_process :: (frames: u32, data: *void) -> s32 #c_call {
    card := cast(*Card) data;
    for c: 0..card.out_count - 1 {
        out := cast(*float) jack.jack_port_get_buffer(card.outs[c], frames);
        if !out continue;
        for f: 0..cast(int) frames - 1 out[f] = ifx card.signal == .RAMP then ramp(card.sent + f, c) else tone(card.sent + f, c, card.rate);
    }
    card.sent += frames;
    for c: 0..card.in_count - 1 {
        input := cast(*float) jack.jack_port_get_buffer(card.ins[c], frames);
        if !input continue;
        for f: 0..cast(int) frames - 1 {
            at := (card.heard + f) * card.in_count + c;
            if at < card.tape.count card.tape[at] = input[f];
        }
    }
    card.heard += frames;
    return 0;
}

// `plays_into`: how many channels miniaudio can play into it, `records_from`: how many it can record.
open_card :: (t: *Test, name: string, plays_into: int, records_from: int, rate: int, signal := Signal.RAMP, seconds := 4) -> *Card {
    card := New(Card);
    card.client = jack.jack_client_open(temp_c_string(name), NO_START_SERVER, null);
    if !expect(card.client != null, "the card can't connect") exit(1);
    card.in_count = plays_into;
    card.out_count = records_from;
    card.signal = signal;
    card.rate = xx rate;
    card.tape = NewArray(rate * seconds * plays_into, float);
    for c: 0..plays_into - 1   card.ins[c]  = jack.jack_port_register(card.client, temp_c_string(tprint("playback_%", c + 1)), JACK_AUDIO, IS_INPUT  | IS_PHYSICAL | IS_TERMINAL, 0);
    for c: 0..records_from - 1 card.outs[c] = jack.jack_port_register(card.client, temp_c_string(tprint("capture_%", c + 1)),  JACK_AUDIO, IS_OUTPUT | IS_PHYSICAL | IS_TERMINAL, 0);
    jack.jack_set_process_callback(card.client, card_process, card);
    expect_equal(jack.jack_activate(card.client), 0);
    // PipeWire tells other clients of new ports a little later.
    for 1..100 {
        found := ports_of(card.client, tprint("%:", name), IS_PHYSICAL);
        defer array_free(found);
        if found.count == plays_into + records_from return card;
        sleep_milliseconds(20);
    }
    fail(t, "the card's ports didn't appear");
    return card;
}

close_card :: (card: *Card) {
    if card.client jack.jack_client_close(card.client);
    array_free(card.tape);
    free(card);
}

// ---- What came through -------------------------------------------------------------------------------------------------

// The program's side: plays and records the same signals as the card.
Program :: struct {
    signal: Signal;
    channels: int;
    rate: float64;
    played: s64;
    calls: s64;
    tape: [] float;
    heard: s64;
    other_sizes: s64;   // calls of another size than the first
    size: int;
}

program_callback :: (p: *Program, output: [] float, input: [] float, frames: int) {
    if !p.size p.size = frames;
    if frames != p.size p.other_sizes += 1;
    if output.count && input.count {
        // Both at once: what comes in goes out.
        for input output[it_index] = it;
    } else if output.count {
        for f: 0..frames - 1 for c: 0..p.channels - 1
            output[f * p.channels + c] = ifx p.signal == .RAMP then ramp(p.played + f, c) else tone(p.played + f, c, p.rate);
        p.played += frames;
    }
    for input {
        at := p.heard * p.channels + it_index;
        if at < p.tape.count p.tape[at] = it;
    }
    if input.count p.heard += frames;
    p.calls += 1;
}

wait_for_count :: (counter: *s64, at_least: s64, ms := 10000) -> bool {
    for 1..ms / 5 {
        if atomic_read(counter) >= at_least return true;
        sleep_milliseconds(5);
    }
    return false;
}

Ramp_Result :: struct {
    longest: int;       // the longest stretch of frames without a gap
    wrong: int;         // frames that aren't silent and aren't a frame of the ramp, in all channels
    gaps: int;
    connecting: int;    // before the first whole frame or after the last: frames with a channel that's silent yet, as each is connected by itself
}

// Reads each frame back to its number. A busy machine can leave gaps between blocks, and those are counted. A sample that isn't exactly one
// that was sent is wrong, and so is a NaN, a channel in another's place, or one that's silent beside others that aren't.
read_ramp :: (tape: [] float, channels: int, frames: s64) -> Ramp_Result {
    r: Ramp_Result;
    run, partial := 0;
    previous := -1;
    whole_before := false;
    for f: 0..min(frames, tape.count / channels) - 1 {
        n := -1;
        silent := 0;
        exact := true;
        for c: 0..channels - 1 {
            x := tape[f * channels + c];
            if x == 0 { silent += 1; continue; }
            step := x * 65536 - 1 - 8192 * c;
            if !(step >= 0 && step < STEPS) { exact = false; break; }
            if n < 0 n = cast(int) step;
            if !(x == ramp(n, c)) exact = false;
        }
        if !exact { r.wrong += 1; n = -1; }
        else if silent && n >= 0 { partial += 1; n = -1; }
        else if n >= 0 {
            if whole_before r.wrong += partial; else r.connecting += partial;
            partial = 0;
            whole_before = true;
        }
        if n >= 0 && previous >= 0 && n == (previous + 1) % STEPS run += 1;
        else { if run > 0 r.gaps += 1; run = ifx n >= 0 then 1 else 0; }
        r.longest = max(r.longest, run);
        previous = n;
    }
    r.connecting += partial;
    return r;
}

check_ramp :: (t: *Test, what: string, tape: [] float, channels: int, frames: s64, rate: int) {
    r := read_ramp(tape, channels, frames);
    log(t, "%: % frames on end, % gaps, % wrong, % while connecting, of %", what, r.longest, r.gaps, r.wrong, r.connecting, frames);
    expect_equal(r.wrong, 0, tprint("%: samples that nobody sent", what));
    expect(r.longest >= rate / 2, tprint("%: only % frames on end are what was sent", what, r.longest));
}

// The level of the tone and of all else, in the stretch of 0.1 s with the least of that.
check_tone :: (t: *Test, what: string, tape: [] float, channels: int, frames: s64, rate: int) {
    count := rate / 10;
    for c: 0..channels - 1 {
        best_level, best_rest: float64 = 0, FLOAT64_MAX;
        first := 0;
        while first + count <= min(frames, tape.count / channels) {
            re, im, power: float64;
            for i: 0..count - 1 {
                x := cast(float64) tape[(first + i) * channels + c];
                angle := TAU * TONES[c] * i / rate;
                re += x * cos(angle);
                im += x * sin(angle);
                power += x * x;
            }
            level := 2 * sqrt(re * re + im * im) / count;
            rest := sqrt(2 * max(power / count - level * level / 2, 0.0));
            if level > 0.01 && rest < best_rest { best_level = level; best_rest = rest; }
            first += count / 2;
        }
        log(t, "%, channel %: % at % Hz, want %, and % beside it", what, c, best_level, TONES[c], LEVELS[c], best_rest);
        expect_near(best_level, LEVELS[c], 0.01 * LEVELS[c]);
        assert_that(best_rest, less_than(0.005 * LEVELS[c]));
    }
}

// Runs `body` on a thread of its own and ends the test program if it doesn't come back, as nothing can be let go of then.
in_time :: (t: *Test, what: string, data: *void, body: (data: *void) -> s64) -> s64 {
    Job :: struct { data: *void; body: (data: *void) -> s64; result: s64; }
    job := Job.{data, body, 0};
    thread: Thread;
    thread_init(*thread, (thread: *Thread) -> s64 {
        job := cast(*Job) thread.data;
        job.result = job.body(job.data);
        return 0;
    });
    thread.data = *job;
    thread_start(*thread);
    if !thread_is_done(*thread, 10000) {
        fail(t, tprint("% didn't return in 10 s", what));
        exit(1);
    }
    thread_deinit(*thread);
    return job.result;
}

// ---- The tests ---------------------------------------------------------------------------------------------------------

// Why nothing can be tested here, or "".
missing :: (t: *Test) -> string {
    if !virtual_folder() return "not started by tests/virtual/run.sh";
    if !virtual_secret() { fail(t, "no secret in MINIAUDIO_VIRTUAL: nothing is started"); return "no secret"; }
    if !load_jack() return "there's no JACK library (libjack.so.0) on this system";
    result := run_command("/bin/sh", "-c", ifx is_pipewire then "command -v pipewire >/dev/null" else "command -v jackd >/dev/null");
    if result.type != .EXITED || result.exit_code != 0 return ifx is_pipewire then "libjack is PipeWire's, and there's no pipewire on this system" else "there's no jackd on this system";
    log(t, "libjack %, with %, process %", to_string(jack.jack_get_version_string()), ifx is_pipewire then "PipeWire" else "jackd", Posix.getpid());
    return "";
}

// Plays one way and records the other, in devices of their own or in one, and checks each sample or each tone.
round_trip :: (t: *Test, server_rate: int, block: int, rate: int, channels: int, period: int, duplex := false) {
    log(t, "--- server: % Hz in blocks of %. Program: % Hz, % channels, periods of %%", server_rate, block, rate, channels, period, ifx duplex then ", both at once" else "");
    server := start_server(t, server_rate, block);
    defer end_server(server);
    signal := ifx rate == server_rate then Signal.RAMP else .TONE;
    // Two cards, as a real computer's microphone doesn't wait for its speakers.
    microphone := open_card(t, "microphone", 0, channels, server_rate, signal);
    defer close_card(microphone);
    speakers := open_card(t, "speakers", channels, 0, server_rate, signal);
    defer close_card(speakers);

    audio, error := open_miniaudio(.JACK);
    defer close(*audio);
    if !expect(error.kind == .NONE, error_text(error)) return;
    expect_equal(audio.backend, Miniaudio_Backend.JACK);

    player := Program.{signal = signal, channels = channels, rate = xx rate};
    recorder := Program.{signal = signal, channels = channels, rate = xx rate};
    recorder.tape = NewArray(rate * 4 * channels, float);
    defer array_free(recorder.tape);

    config := Miniaudio_Device_Config.{sample_rate = rate, playback_channels = channels, capture_channels = channels, period_frames = period};
    devices: [2] Miniaudio_Device;
    defer for * devices close(it);
    if duplex {
        config.kind = .DUPLEX;
        devices[0], error = open_device(*audio, config, *recorder, program_callback);
        if !expect(error.kind == .NONE, error_text(error)) return;
    } else {
        config.kind = .PLAYBACK;
        devices[0], error = open_device(*audio, config, *player, program_callback);
        if !expect(error.kind == .NONE, error_text(error)) return;
        config.kind = .CAPTURE;
        devices[1], error = open_device(*audio, config, *recorder, program_callback);
        if !expect(error.kind == .NONE, error_text(error)) return;
    }
    for devices if it.handle {
        expect_equal(it.backend, Miniaudio_Backend.JACK);
        expect_equal(it.sample_rate, rate);
        expect_equal(it.device_sample_rate, server_rate);
        expect_equal(it.period_frames, block);
    }
    for * devices if it.handle {
        error = start(it);
        expect(error.kind == .NONE, error_text(error));
        expect(is_started(it.*));
    }
    heard_before := speakers.heard;
    expect(wait_for_count(*recorder.heard, rate * 3 / 2), tprint("% frames recorded in 10 s", recorder.heard));
    expect(wait_for_count(*speakers.heard, heard_before + server_rate * 3 / 2), "the card heard too little");
    for * devices if it.handle {
        error = stop(it);
        expect(error.kind == .NONE, error_text(error));
        expect(!is_started(it.*));
    }
    calls := recorder.calls + player.calls;
    sleep_milliseconds(50);
    expect_equal(recorder.calls + player.calls, calls, "called after stop");
    expect_equal(recorder.other_sizes + player.other_sizes, 0, "not every call had the same size");

    if signal == .RAMP {
        check_ramp(t, "played",   speakers.tape, channels, speakers.heard, server_rate);
        check_ramp(t, "recorded", recorder.tape, channels, recorder.heard, rate);
    } else {
        check_tone(t, "played",   speakers.tape, channels, speakers.heard, server_rate);
        check_tone(t, "recorded", recorder.tape, channels, recorder.heard, rate);
    }
}

jack_plays_and_records_exactly :: (t: *Test) {
    reason := missing(t);
    if reason skip(t, reason);
    round_trip(t, 48000, 256, 48000, 2, 256);
    round_trip(t, 44100, 256, 44100, 2, 256);
} @test

jack_converts_rates :: (t: *Test) {
    reason := missing(t);
    if reason skip(t, reason);
    round_trip(t, 48000, 256, 44100, 2, 256);
    round_trip(t, 44100, 256, 48000, 2, 256);
} @test

jack_does_both_at_once :: (t: *Test) {
    reason := missing(t);
    if reason skip(t, reason);
    round_trip(t, 48000, 256, 48000, 2, 256, duplex = true);
    round_trip(t, 44100, 256, 48000, 2, 256, duplex = true);
} @test

jack_takes_the_servers_blocks_and_channels :: (t: *Test) {
    reason := missing(t);
    if reason skip(t, reason);
    round_trip(t, 48000, 64, 48000, 1, 480);
    round_trip(t, 48000, 1024, 48000, 6, 256);
    round_trip(t, 96000, 512, 48000, 2, 480);
} @test

// A device beside a card, for tests of what happens to it.
Playing :: struct {
    server: *Server;
    card: *Card;
    audio: Miniaudio_Context;
    program: Program;
    device: Miniaudio_Device;
}

open_playing :: (t: *Test, p: *Playing, kind := Miniaudio_Device_Kind.PLAYBACK, channels := 2, card_channels := 2) {
    RATE :: 48000;
    p.server = start_server(t, RATE, 256);
    p.card = open_card(t, "card", card_channels, card_channels, RATE, seconds = 10);
    error: Miniaudio_Error;
    p.audio, error = open_miniaudio(.JACK);
    expect(error.kind == .NONE, error_text(error));
    p.program = .{channels = channels, rate = RATE, signal = .RAMP};
    p.program.tape = NewArray(RATE * 10 * channels, float);
    p.device, error = open_device(*p.audio, .{kind = kind, sample_rate = RATE, playback_channels = channels, capture_channels = channels}, *p.program, program_callback);
    if !expect(error.kind == .NONE, error_text(error)) exit(1);
}

close_playing :: (t: *Test, p: *Playing) {
    in_time(t, "close of the device", *p.device, close_device_job);
    in_time(t, "close of the context", *p.audio, (data: *void) -> s64 { close(cast(*Miniaudio_Context) data); return 0; });
    in_time(t, "close of the card", p.card, (data: *void) -> s64 { close_card(cast(*Card) data); return 0; });
    array_free(p.program.tape);
    end_server(p.server);
}

start_device_job :: (data: *void) -> s64 { return cast(s64) start(cast(*Miniaudio_Device) data).kind; }
stop_device_job  :: (data: *void) -> s64 { return cast(s64) stop(cast(*Miniaudio_Device) data).kind; }
close_device_job :: (data: *void) -> s64 { close(cast(*Miniaudio_Device) data); return 0; }

jack_starts_again :: (t: *Test) {
    reason := missing(t);
    if reason skip(t, reason);
    for kind: Miniaudio_Device_Kind.[.PLAYBACK, .CAPTURE, .DUPLEX] {
        p: Playing;
        open_playing(t, *p, kind);
        defer close_playing(t, *p);
        for 1..5 {
            before := p.program.calls;
            expect_equal(in_time(t, "start", *p.device, start_device_job), 0);
            expect(wait_for_count(*p.program.calls, before + 10), tprint("%, round %: % calls in 10 s", kind, it, p.program.calls - before));
            expect_equal(in_time(t, "stop", *p.device, stop_device_job), 0);
            calls := p.program.calls;
            sleep_milliseconds(30);
            expect_equal(p.program.calls, calls, "called after stop");
        }
    }
} @test

// The server changes its block size while a device runs, as JACK's control programs let their user do.
jack_block_size_changes :: (t: *Test) {
    reason := missing(t);
    if reason skip(t, reason);
    for kind: Miniaudio_Device_Kind.[.PLAYBACK, .CAPTURE, .DUPLEX] {
        p: Playing;
        open_playing(t, *p, kind);
        defer close_playing(t, *p);
        expect_equal(in_time(t, "start", *p.device, start_device_job), 0);
        for block: u32.[1024, 64, 4096, 256] {
            // miniaudio keeps room for five of the blocks that there were when it was opened, between the two sides. With larger ones, sound is lost.
            if kind == .DUPLEX && block == 4096 continue;
            expect_equal(jack.jack_set_buffer_size(p.card.client, block), 0);
            // What came in before the new size is left out.
            sleep_milliseconds(200);
            expect_equal(jack.jack_get_buffer_size(p.card.client), block);
            tape  := ifx kind == .CAPTURE then p.program.tape   else p.card.tape;
            heard := ifx kind == .CAPTURE then *p.program.heard else *p.card.heard;
            before := atomic_read(heard);
            if !expect(wait_for_count(heard, before + 24000), tprint("%, blocks of %: nothing more comes", kind, block)) break;
            r := read_ramp(array_view(tape, before * 2), 2, 24000);
            log(t, "%, blocks of %: % frames on end, % gaps, % wrong", kind, block, r.longest, r.gaps, r.wrong);
            expect_equal(r.wrong, 0);
            expect(r.longest >= 12000, tprint("%, blocks of %: only % frames on end", kind, block, r.longest));
        }
        expect_equal(in_time(t, "stop", *p.device, stop_device_job), 0);
    }
} @test

// The server is killed while a device runs. The device has to notice, and everything has to come back.
jack_server_goes_away :: (t: *Test) {
    reason := missing(t);
    if reason skip(t, reason);
    for kind: Miniaudio_Device_Kind.[.PLAYBACK, .CAPTURE, .DUPLEX] for stop_first: 0..1 {
        p: Playing;
        open_playing(t, *p, kind);
        expect_equal(in_time(t, "start", *p.device, start_device_job), 0);
        expect(wait_for_count(*p.program.calls, 10));
        kill_server(p.server);
        stopped := 0;
        for 1..300 { if !is_started(p.device) { stopped = it * 10; break; } sleep_milliseconds(10); }
        calls := p.program.calls;
        sleep_milliseconds(100);
        expect(stopped > 0, tprint("%: is_started stays true", kind));
        expect_equal(p.program.calls, calls, "called without a server");
        if stop_first {
            in_time(t, "stop", *p.device, stop_device_job);
            expect(in_time(t, "start", *p.device, start_device_job) != 0, "started without a server");
        }
        close_playing(t, *p);
    }
} @test

jack_without_a_server :: (t: *Test) {
    reason := missing(t);
    if reason skip(t, reason);
    s := New(Server);
    point_at(t, s);
    defer end_server(s);
    audio, error := open_miniaudio(.JACK);
    expect_equal(error.kind, Miniaudio_Error_Kind.NO_BACKEND);
    expect(audio.handle == null);
    log(t, "%", error_text(error));
    // The next one is taken then.
    audio, error = open_miniaudio(.JACK, .NULL);
    expect_equal(error.kind, Miniaudio_Error_Kind.NONE);
    expect_equal(audio.backend, Miniaudio_Backend.NULL);
    close(*audio);
} @test

jack_names_and_formats :: (t: *Test) {
    reason := missing(t);
    if reason skip(t, reason);
    server := start_server(t, 44100, 256);
    defer end_server(server);
    card := open_card(t, "card", 4, 3, 44100);
    defer close_card(card);
    audio, error := open_miniaudio(.JACK);
    defer close(*audio);
    require(error.kind == .NONE, error_text(error));
    for capture: 0..1 {
        kind := ifx capture then Miniaudio_Device_Kind.CAPTURE else .PLAYBACK;
        name := ifx capture then "Default Capture Device" else "Default Playback Device";
        ports := ifx capture then 3 else 4;
        infos: [] Miniaudio_Device_Info;
        if capture infos, error = capture_devices(*audio); else infos, error = playback_devices(*audio);
        defer free_devices(infos);
        expect(error.kind == .NONE, error_text(error));
        // The one device there is: all physical ports of the server together.
        if expect_equal(infos.count, 1) expect(infos[0].name == name && infos[0].is_default, infos[0].name);
        formats: [] Miniaudio_Native_Format;
        formats, error = native_formats(*audio, kind);
        defer array_free(formats);
        expect(error.kind == .NONE, error_text(error));
        if expect_equal(formats.count, 1) expect(formats[0].format == .F32 && formats[0].channels == ports && formats[0].sample_rate == 44100, tprint("%", formats[0]));
        // Zeros in the config are the server's own.
        program := Program.{channels = ports};
        device: Miniaudio_Device;
        device, error = open_device(*audio, .{kind = kind}, *program, program_callback);
        defer close(*device);
        if !expect(error.kind == .NONE, error_text(error)) continue;
        expect_equal(device.sample_rate, 44100);
        expect_equal(device.period_frames, 256);
        expect_equal(ifx capture then device.capture_channels else device.playback_channels, ports);
        expect_equal(ifx capture then device.capture_name else device.playback_name, name);
    }
} @test

// Another sound card is plugged in between opening and starting. miniaudio 0.11.26 read past the end of its list of ports then: see
// tools/header_changes.jai.
jack_card_comes_before_start :: (t: *Test) {
    reason := missing(t);
    if reason skip(t, reason);
    for kind: Miniaudio_Device_Kind.[.PLAYBACK, .CAPTURE, .DUPLEX] {
        p: Playing;
        open_playing(t, *p, kind);
        defer close_playing(t, *p);
        second := open_card(t, "second", 6, 6, 48000);
        defer close_card(second);
        expect_equal(in_time(t, "start", *p.device, start_device_job), 0, tprint("%", kind));
        expect(wait_for_count(*p.program.calls, 10), "it doesn't run");
    }
} @test

threads_of_this_process :: () -> int {
    count := 0;
    visit_files("/proc/self/task", false, *count, (info: *File_Visit_Info, count: *int) { count.* += 1; }, visit_files = false, visit_directories = true);
    return count;
}

// A sound card that can't record. miniaudio 0.11.26 left a JACK client behind for each try, with its threads: see tools/header_changes.jai.
jack_failed_open_leaves_nothing :: (t: *Test) {
    reason := missing(t);
    if reason skip(t, reason);
    server := start_server(t, 48000, 256);
    defer end_server(server);
    card := open_card(t, "card", 2, 0, 48000);
    defer close_card(card);
    audio, error := open_miniaudio(.JACK);
    defer close(*audio);
    require(error.kind == .NONE, error_text(error));
    program := Program.{channels = 2};
    before := threads_of_this_process();
    expect(before > 1, "the threads can't be counted");
    for 1..10 {
        device: Miniaudio_Device;
        device, error = open_device(*audio, .{kind = .CAPTURE}, *program, program_callback);
        expect_equal(error.kind, Miniaudio_Error_Kind.DEVICE_FAILED);
        expect(device.handle == null);
    }
    sleep_milliseconds(100);
    expect_equal(threads_of_this_process(), before);
} @test

// ---- Memory that runs out ----------------------------------------------------------------------------------------------

// This program's malloc, calloc, realloc and free, which come before the C library's for everyone in it: the archive's miniaudio and libjack
// too. They are the C library's own, except while `scarce` is armed. Then the first allocation of `size` that this program's own code asks
// for on `thread` gets nothing: one of miniaudio's, as the test arms it only around a call into the archive. Libraries such as libjack may
// ask for that size too, and get it. What that thread is given is written down until it's freed.
Scarce :: struct {
    thread: u64;
    size: u64;
    armed: bool;
    looking: bool;          // while the caller is found, which may allocate
    refused: s32;
    passed_over: s32;       // allocations of `size` for a library
    given: [4096] *void;    // null once freed
    given_sizes: [4096] u64;
    count: s32;
}

scarce: Scarce;

Dl_Info :: struct { file: *u8; base: *void; symbol: *u8; symbol_address: *void; }

libc :: #system_library "libc";
libc_malloc  :: (size: u64) -> *void #c_call #foreign libc "__libc_malloc";
libc_calloc  :: (count: u64, size: u64) -> *void #c_call #foreign libc "__libc_calloc";
libc_realloc :: (memory: *void, size: u64) -> *void #c_call #foreign libc "__libc_realloc";
libc_free    :: (memory: *void) #c_call #foreign libc "__libc_free";
this_thread  :: () -> u64 #c_call #foreign libc "pthread_self";
backtrace    :: (addresses: **void, count: s32) -> s32 #c_call #foreign libc;
dladdr       :: (address: *void, info: *Dl_Info) -> s32 #c_call #foreign libc;

// Whether the code that called malloc is this program's (with the archive in it), not a library's.
called_from_this_program :: () -> bool #c_call {
    addresses: [3] *void;
    // 0 is in here, 1 in scarce_malloc, 2 in its caller.
    if backtrace(addresses.data, 3) < 3 return false;
    caller, this: Dl_Info;
    if !dladdr(addresses[2], *caller) || !dladdr(cast(*void) scarce_malloc, *this) return false;
    return caller.base == this.base;
}

keep_track :: (memory: *void, size: u64) #c_call {
    if memory && scarce.count < scarce.given.count {
        scarce.given[scarce.count] = memory;
        scarce.given_sizes[scarce.count] = size;
        scarce.count += 1;
    }
}

forget :: (memory: *void) #c_call {
    if memory for i: 0..scarce.count - 1 if scarce.given[i] == memory { scarce.given[i] = null; break; }
}

watched :: () -> bool #c_call { return scarce.armed && !scarce.looking && this_thread() == scarce.thread; }

#program_export "malloc"
scarce_malloc :: (size: u64) -> *void #c_call {
    if !watched() return libc_malloc(size);
    if size == scarce.size && !scarce.refused {
        scarce.looking = true;
        ours := called_from_this_program();
        scarce.looking = false;
        if ours { scarce.refused += 1; return null; }
        scarce.passed_over += 1;
    }
    memory := libc_malloc(size);
    keep_track(memory, size);
    return memory;
}

#program_export "calloc"
scarce_calloc :: (count: u64, size: u64) -> *void #c_call {
    memory := libc_calloc(count, size);
    if watched() keep_track(memory, count * size);
    return memory;
}

#program_export "realloc"
scarce_realloc :: (memory: *void, size: u64) -> *void #c_call {
    moved := libc_realloc(memory, size);
    if moved || !size forget(memory);   // on failure the old block stays
    if moved && watched() keep_track(moved, size);
    return moved;
}

#program_export "free"
scarce_free :: (memory: *void) #c_call {
    forget(memory);
    libc_free(memory);
}

// Opening fails for want of memory, where miniaudio makes the list of the device's ports: for capture, for playback, and for playback once the
// capture side is ready. miniaudio 0.11.26 left its JACK client behind then, with the device's address in its callbacks, and the server's
// list of ports, and the capture side's buffer: see tools/header_changes.jai.
jack_open_without_memory_leaves_nothing :: (t: *Test) {
    reason := missing(t);
    if reason skip(t, reason);
    server := start_server(t, 48000, 256);
    defer end_server(server);
    // Lists of a pointer for each port. jackd2 asks for 24 bytes too, as it registers ports: for .DUPLEX, before miniaudio's list for playback.
    PLAYS_INTO :: 3;
    RECORDS_FROM :: 5;
    card := open_card(t, "card", PLAYS_INTO, RECORDS_FROM, 48000);
    defer close_card(card);
    audio, error := open_miniaudio(.JACK);
    defer close(*audio);
    require(error.kind == .NONE, error_text(error));
    // Once before, as the first call loads what it needs.
    addresses: [3] *void;
    backtrace(addresses.data, 3);
    before := threads_of_this_process();
    for kind: Miniaudio_Device_Kind.[.CAPTURE, .PLAYBACK, .DUPLEX] {
        ports := ifx kind == .CAPTURE then RECORDS_FROM else PLAYS_INTO;
        config := Raw.device_config.{kind = cast(s32) kind};
        device: *Raw.device;
        scarce.count = 0;
        scarce.refused = 0;
        scarce.passed_over = 0;
        scarce.size = xx (ports * size_of(*void));
        scarce.thread = this_thread();
        scarce.armed = true;
        code := Raw.device_open(audio.handle, *config, *device);
        scarce.armed = false;
        log(t, "%: % bytes refused % time, given % times to a library", kind, scarce.size, scarce.refused, scarce.passed_over);
        expect_equal(scarce.refused, 1, tprint("%: miniaudio asked for no % bytes", kind, scarce.size));
        expect_equal(code, -4, tprint("%: not MA_OUT_OF_MEMORY", kind));   // MA_OUT_OF_MEMORY
        if device Raw.device_close(device);
        left: [..] u64;
        left.allocator = temp;
        for i: 0..scarce.count - 1 if scarce.given[i] array_add(*left, scarce.given_sizes[i]);
        expect_equal(left.count, 0, tprint("%: of the % allocations while it opened, these are left, by size: %", kind, scarce.count, left));
        scarce.count = 0;
    }
    sleep_milliseconds(100);
    expect_equal(threads_of_this_process(), before);
} @test

} // Linux

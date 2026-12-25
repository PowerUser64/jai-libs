// The audio thread's allocator. Allocating on the audio thread can wait on a lock held by another thread, and an
// audio thread that waits drops out, so `process` runs with this as `context.allocator`, and temporary storage that
// overflows falls back to it too. What it does when called is up to [audio_allocation_policy].

// What happens when the audio thread allocates, resizes or frees.
Audio_Allocation_Policy :: enum u8 {
    STOP;       // print what happened and stop the program at once: the default, so it's found while developing
    REPORT;     // print it the first time, then carry on, using the heap
    COUNT;      // count it in the instance's `audio_allocations` and carry on: for tests
    ALLOW;      // carry on silently, using the heap
}

// The policy for every plugin in this library. Set it before the host creates an instance, such as from the plugin's
// `init` hook, or from a test. While a host renders offline (see set_offline in instance.jai), it's ALLOW, as nobody
// waits for the sound then; the allocations are still counted.
audio_allocation_policy := Audio_Allocation_Policy.STOP;

#scope_module

Audio_Allocator_State :: struct {
    instance: *Plugin_Instance;
    reported: bool;
    offline: bool;      // what the block being processed says: see begin_block
}

audio_allocator_proc :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, allocator_data: *void) -> *void {
    state := cast(*Audio_Allocator_State) allocator_data;
    heap := Allocator.{default_allocator_proc, null};
    counts := mode == .ALLOCATE || mode == .RESIZE || mode == .FREE;
    // Offline, nobody waits for the block, so it isn't wrong: see set_offline.
    offline := state && state.offline;
    if counts {
        if state && state.instance atomic_add(*state.instance.audio_allocations, 1);
        policy := ifx offline then Audio_Allocation_Policy.ALLOW else audio_allocation_policy;
        if #complete policy == {
            case .STOP;
                print_audio_allocation(mode, size, state);
                stop_for_audio_allocation();
            case .REPORT;
                if state && !state.reported { state.reported = true; print_audio_allocation(mode, size, state); }
            case .COUNT; #through;
            case .ALLOW;
        }
    }
    return heap.proc(mode, size, old_size, old_memory, heap.data);
}

print_audio_allocation :: (mode: Allocator_Mode, size: s64, state: *Audio_Allocator_State) {
    name := ifx state && state.instance && state.instance.class then state.instance.class.info.name else "a plugin";
    // In a fresh context: this one's temporary storage may be what overflowed into this allocator.
    fresh: #Context;
    push_context fresh {
        if mode == .FREE print("audio-plugin: % freed memory on the audio thread, in process or an event.\n", name, to_standard_error = true);
        else print("audio-plugin: % allocated % bytes on the audio thread, in process or an event. Allocate in activate instead.\n", name, size, to_standard_error = true);
    }
}

default_allocator_proc :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, allocator_data: *void) -> *void {
    // The heap a fresh #Context starts with.
    fresh: #Context;
    return fresh.allocator.proc(mode, size, old_size, old_memory, fresh.allocator.data);
}

stop_for_audio_allocation :: () {
    fresh: #Context;
    push_context fresh {
        print("audio-plugin: stopping. Set audio_allocation_policy to .REPORT or .ALLOW to carry on instead.\n", to_standard_error = true);
    }
    debug_break();
}

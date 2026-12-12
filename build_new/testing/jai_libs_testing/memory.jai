// Leak checks. A test runs with an allocator in its context that passes every request on to the one that was there, and remembers what is still
// allocated. What's left when the test and its cleanups are done has leaked, and fails it, at the line that asked for it.
//
// Only memory that came through the context's allocator counts. What a test takes from temporary storage, from an allocator of its own, or in a C
// library isn't looked at. But handing such memory to the test's allocator to free or resize is a mistake, and fails the test, once. A block that's freed
// twice looks the same, so it isn't passed on, which could damage the heap.
//
// One test runs in a process, so there's one table.

#scope_module

begin_tracking :: (parent: Allocator) -> Allocator {
    memory_parent = parent;
    tracking = true;
    a: Allocator;
    a.proc = tracking_allocator;
    return a;
}

end_tracking :: () {
    lock_table();
    tracking = false;
    unlock_table();
    // One failure for each place that leaked.
    Place :: struct { where: Where; count: int; bytes: int; }
    places: [..] Place;
    places.allocator = memory_parent;
    for * b: blocks {
        if !is_block(b.memory) continue;
        found := false;
        for * places if it.where.file == b.where.file && it.where.line == b.where.line {
            it.count += 1;
            it.bytes += b.size;
            found = true;
            break;
        }
        if found continue;
        p: Place;
        p.where = b.where;
        p.count = 1;
        p.bytes = b.size;
        array_add(*places, p);
    }
    for places {
        loc: Source_Code_Location;
        loc.fully_pathed_filename = ifx it.where.file.count then it.where.file else "(somewhere)";
        loc.line_number = it.where.line;
        record_failure(tprint("leaked % bytes in % allocations made here, in %", it.bytes, it.count, it.where.procedure), loc);
    }
}

#scope_file

Where :: struct { file: string; line: int; procedure: string; }
Block :: struct { memory: *void; size: int; where: Where; }

memory_parent: Allocator;
tracking: bool;
bad_free_reported: bool;
table_lock: s64;

// A table with open addressing, at most half full. A block that has gone leaves GONE in its place, so that those that were put after it are still found.
blocks: [] Block;
used: int;         // places that aren't empty, with or without a block
GONE_ADDRESS :: 1;

is_block :: (memory: *void) -> bool { return memory != null && memory != cast(*void) GONE_ADDRESS; }

lock_table :: () {
    while true {
        taken := compare_and_swap(*table_lock, 0, 1);
        if taken break;
    }
}
unlock_table :: () { atomic_exchange(*table_lock, 0); }

tracking_allocator :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, allocator_data: *void) -> *void {
    parent := memory_parent;
    if !tracking return parent.proc(mode, size, old_size, old_memory, parent.data);
    if mode == .FREE {
        if !old_memory return null;
        lock_table();
        known := forget(old_memory);
        unlock_table();
        if !known { report_bad_free("freed"); return null; }
        return parent.proc(mode, size, old_size, old_memory, parent.data);
    }
    if mode == .ALLOCATE || mode == .RESIZE {
        if mode == .RESIZE && old_memory {
            lock_table();
            known := forget(old_memory);
            unlock_table();
            if !known {
                report_bad_free("resized");
                return parent.proc(mode, size, old_size, old_memory, parent.data);
            }
        }
        memory := parent.proc(mode, size, old_size, old_memory, parent.data);
        if memory {
            where := who_asked();
            lock_table();
            remember(memory, size, where);
            unlock_table();
        }
        return memory;
    }
    return parent.proc(mode, size, old_size, old_memory, parent.data);
}

report_bad_free :: (what: string) {
    if bad_free_reported return;
    bad_free_reported = true;
    where := who_asked();
    loc: Source_Code_Location;
    loc.fully_pathed_filename = ifx where.file.count then where.file else "(somewhere)";
    loc.line_number = where.line;
    record_failure(tprint("% memory that isn't the test's: already freed, or from another allocator", what), loc);
}

place_of :: (memory: *void) -> int {
    h := cast(u64) memory;
    h ^= h >> 32;
    h *= 0x9E37_79B9_7F4A_7C15;
    h ^= h >> 29;
    return cast(int) (h & cast(u64) (blocks.count - 1));
}

remember :: (memory: *void, size: int, where: Where) {
    if (used + 1) * 2 > blocks.count make_room();
    i := place_of(memory);
    while is_block(blocks[i].memory) i = (i + 1) & (blocks.count - 1);
    if !blocks[i].memory used += 1;
    blocks[i].memory = memory;
    blocks[i].size = size;
    blocks[i].where = where;
}

forget :: (memory: *void) -> bool {
    if !blocks.count return false;
    i := place_of(memory);
    while blocks[i].memory {
        if blocks[i].memory == memory {
            blocks[i].memory = cast(*void) GONE_ADDRESS;
            return true;
        }
        i = (i + 1) & (blocks.count - 1);
    }
    return false;
}

// A new table, without the places of blocks that have gone.
make_room :: () {
    old := blocks;
    live := 0;
    for * old if is_block(it.memory) live += 1;
    count := 1024;
    while count < live * 4 count *= 2;
    bytes := count * size_of(Block);
    blocks.data = memory_parent.proc(.ALLOCATE, bytes, 0, null, memory_parent.data);
    blocks.count = count;
    memset(blocks.data, 0, bytes);
    used = 0;
    for * old if is_block(it.memory) remember(it.memory, it.size, it.where);
    if old.data memory_parent.proc(.FREE, 0, old.count * size_of(Block), old.data, memory_parent.data);
}

// The innermost procedure of this repository's that isn't in this module, so that the line named is the library's or the test's, and not `array_add`'s. Any
// other procedure outside this module if there's none. It only says where to look: nothing is decided by it.
who_asked :: () -> Where {
    other: Where;
    node := context.stack_trace;
    while node {
        if node.info {
            file := node.info.location.fully_pathed_filename;
            if !starts(file, THIS_MODULE) {
                w: Where;
                w.file = file;
                w.line = node.line_number;
                w.procedure = node.info.name;
                if repository.count && starts(file, repository) return w;
                if !other.file.count other = w;
            }
        }
        node = node.next;
    }
    return other;
}

THIS_MODULE :: #filepath;

starts :: (s: string, prefix: string) -> bool {
    if s.count < prefix.count return false;
    start := s;
    start.count = prefix.count;
    return start == prefix;
}

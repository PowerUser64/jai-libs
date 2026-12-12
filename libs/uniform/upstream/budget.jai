// jai-libs: not upstream's. What compiling one pattern may take, so that a pattern from someone else can't take more. Every limit gives
// the status TooLarge or TooNested.
#scope_module

MAX_INSTRUCTIONS :: 100_000;	// was written in the code
MAX_PATTERN :: 1 << 18;			// bytes
MAX_NESTING :: 1000;			// as in Go. Every level is flattened into the one around it, and so copied
MAX_THREAD_MEMORY :: 1 << 22;	// groups times instructions: 16 bytes each, while searching for groups

Budget :: struct {
	bytes: int;			// that the pool has taken: it gives nothing back before the end
	steps: int;			// in the loops that can be quadratic, about 4 ns each
	copies: int;		// of repeated nodes
	max_bytes: int;
	max_steps: int;
	max_copies: int;
	under: Allocator;	// where the pool's blocks come from, and this
}

make_budget :: (max_instructions: int) -> *Budget {
	size := clamp(max_instructions, 0, MAX_INSTRUCTIONS);
	budget := New(Budget);
	budget.max_bytes = 16_000_000 + 480 * size;		// 64 MB at most
	budget.max_steps = 10_000_000 + 400 * size;		// 50 million at most
	budget.max_copies = 2 * size;		// each becomes at least one instruction, so more than this is too large anyway
	budget.under = context.allocator;
	return budget;
}

over :: (budget: *Budget) -> bool {
	return budget.bytes > budget.max_bytes || budget.steps > budget.max_steps || budget.copies > budget.max_copies;
}

charge :: (budget: *Budget, steps: int) {
	budget.steps += steps;
}

charge :: (budget: *Budget, class: *CharClass) {
	budget.steps += class.work;
	class.work = 0;
}

charge_copies :: (budget: *Budget, copies: int) -> within: bool {
	budget.copies += copies;
	return budget.copies <= budget.max_copies;
}

budget_allocator_proc :: (mode: Allocator_Mode, size: s64, old_size: s64, old_memory: *void, data: *void) -> *void {
	budget := cast(*Budget) data;
	if mode == .ALLOCATE || mode == .RESIZE		budget.bytes += size;
	return budget.under.proc(mode, size, old_size, old_memory, budget.under.data);
}

#scope_file

#import "Basic";

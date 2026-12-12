// jai-libs: not upstream's. What ../module.jai needs beside compile.jai and match.jai.

// Searches from start on, with the text before it as context for \b and (?m)^. Fills positions with the start and end of the match and
// then of each group, as offsets into text, or -1 for a group that took no part. With whole, only a match of the whole text counts.
// Doesn't change re, so threads can share one.
search :: (re: *Regexp, text: string, start: int, whole: bool, positions: [] int) -> bool {
	if start < 0 || start > text.count	return false;

	rest := text;
	rest.data += start;
	rest.count -= start;

	// "^" and literal text at the beginning aren't in the program.
	prefix := re.prefix.count;
	if prefix {
		if start != 0 || prefix > text.count	return false;
		if re.prefix_foldcase {
			if ascii_strcasecmp(re.prefix, text) != 0	return false;
		} else {
			if memcmp(re.prefix.data, text.data, prefix) != 0	return false;
		}
		rest.data += prefix;
		rest.count -= prefix;
	}

	anchor := ifx prefix || whole then Prog.Anchor.ANCHORED else .UNANCHORED;
	kind := ifx whole then Prog.MatchKind.kFullMatch else .kFirstMatch;
	if !search_nfa(re.prog, rest, text, start + prefix, anchor, kind, positions)	return false;

	for * positions {
		if it.* >= 0	it.* += start + prefix;
	}
	if prefix && positions.count	positions[0] = 0;
	return true;
}

// Copies of each group's name by its number, or "". From context.allocator.
group_names :: (re: *Regexp_Node, count: int, pool: *Regexp_Pool) -> [] string {
	visit :: (names: *[] string, re: *Regexp_Node, v: *void) -> *void, bool {
		if re.op == .Capture && re.cap < names.count {
			(names.*)[re.cap] = re.name;
		}
		return null, false;
	}
	names := NewArray(count + 1, string);
	{
		push_allocator(pool_allocator_proc, pool.pool);
		walk(*names, re, null, Walk(*[] string, *void).{pre_visit = visit});
	}
	for * names		it.* = copy_string(it.*);	// they're parts of the pattern
	return names;
}

#import "Basic";

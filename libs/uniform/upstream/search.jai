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

// Each group's name by its number, or "". The array is from context.allocator, the names are in re's pool.
group_names :: (re: *Regexp) -> [] string {
	names := NewArray(re.num_capture_groups + 1, string);

	visit :: (names: *[] string, re: *Regexp_Node, v: *void) -> *void, bool {
		if re.op == .Capture && re.cap < names.count {
			(names.*)[re.cap] = re.name;
		}
		return null, false;
	}
	push_allocator(pool_allocator_proc, re.pool.pool);
	walk(*names, re.suffix_regexp, null, Walk(*[] string, *void).{pre_visit = visit});
	return names;
}

// How many bytes the character at pos takes, or 1 for anything invalid and at the end.
rune_size :: (text: string, pos: int) -> int {
	rest := text;
	rest.data += pos;
	rest.count -= pos;
	rune, size := rune_from_string(rest);
	return max(size, 1);
}

#import "Basic";

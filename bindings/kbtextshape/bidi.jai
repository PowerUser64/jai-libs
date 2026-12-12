// The Unicode Bidirectional Algorithm (https://www.unicode.org/reports/tr9/), written from its text: the names P2, X5a, W1 and so on
// are its rules. kb_text_shape decides directions in one pass over the text, and these rules need to look ahead.
// The table of classes is bidi_table.jai, from Unicode's files. `tests/unicode.jai` checks this against all of Unicode's test cases.
//
// Work grows with the length of the text: no rule here scans the same text more than a fixed number of times, at most 63 in N0,
// for brackets 63 deep.

#load "bidi_table.jai";

#scope_module

// What resolving a text gives, one entry for each code point, in temporary storage.
Bidi_Levels :: struct {
    levels: [] u8; // Embedding levels after rule L1, with each whole paragraph taken as one line. Even is left-to-right, odd right-to-left.
    paragraphs: [] u8; // The level of the paragraph that each is in: 0 or 1.
}

// True for text that may have anything but level 0 in a left-to-right paragraph: right-to-left letters, Arabic digits, and explicit
// controls. `find_bidi_class` says exactly, and this is a quick question that may also be true for a few other characters.
may_need_bidi :: (text: string) -> bool {
    i := 0;
    while i < text.count {
        c := text[i];
        // The first byte of a two-byte character below U+0580, or ASCII, or the rest of either.
        if c < 0xD6 { i += 1; continue; }
        next := ifx i + 1 < text.count then text[i + 1] else 0;
        third := ifx i + 2 < text.count then text[i + 2] else 0;
        if c < 0xE0 return true;                                                   // U+0580 to U+07FF
        if c == 0xE0 && next < 0xA4 return true;                                   // U+0800 to U+08FF
        if c == 0xE2 && next == 0x80 && third >= 0x8E && third <= 0x8F return true; // U+200E and U+200F
        if c == 0xE2 && next == 0x80 && third >= 0xA8 && third <= 0xAE return true; // U+2028 to U+202E
        if c == 0xE2 && next == 0x81 && third >= 0xA6 && third <= 0xA9 return true; // U+2066 to U+2069
        if c == 0xEF && next >= 0xAC && next <= 0xBB return true;                  // U+FB00 to U+FEFF
        if c == 0xF0 && next == 0x90 && third >= 0xA0 return true;                 // U+10800 to U+10FFF
        if c == 0xF0 && next == 0x9E && third >= 0xA0 return true;                 // U+1E800 to U+1EFFF
        i += ifx c < 0xF0 then 3 else 4;
    }
    return false;
}

// Bidi_Class B. P1 ends a paragraph after one.
is_paragraph_separator :: (codepoint: u32) -> bool {
    if codepoint > 0x2029 return false;
    return find_bidi_class(codepoint) == .B;
}

find_bidi_class :: (codepoint: u32) -> Bidi_Class {
    low, high := 0, BIDI_STARTS.count - 1;
    while low < high {
        middle := (low + high + 1) / 2;
        if BIDI_STARTS[middle] <= codepoint low = middle; else high = middle - 1;
    }
    return BIDI_CLASSES[low];
}

resolve_bidi :: (codepoints: [] u32, direction: Kbts_Direction) -> Bidi_Levels {
    count := codepoints.count;
    result: Bidi_Levels;
    result.levels = NewArray(count, u8,, temp);
    result.paragraphs = NewArray(count, u8,, temp);
    if !count return result;
    classes := NewArray(count, Bidi_Class,, temp);
    for codepoints classes[it_index] = find_bidi_class(it);

    // P1. A paragraph ends with its separator, and CR LF is one separator.
    start := 0;
    for class, i: classes {
        ends := i == count - 1;
        if class == .B && !ends ends = codepoints[i] != 0x0D || codepoints[i + 1] != 0x0A;
        if !ends continue;
        size := i + 1 - start;
        level: u8;
        if direction == .RTL level = 1;
        else if direction == .DONT_KNOW level = first_strong_level(array_view(classes, start, size), find_matches(array_view(classes, start, size)), 0);
        paragraph := array_view(result.levels, start, size);
        resolve_paragraph(array_view(codepoints, start, size), array_view(classes, start, size), level, paragraph);
        for * array_view(result.paragraphs, start, size) it.* = level;
        start = i + 1;
    }
    return result;
}

// L2. The order in which things with these levels stand on one line, from left to right: `order[0]` is the leftmost one's index.
order_by_level :: (levels: [] u8, order: [] int) {
    highest, lowest_odd: u8 = 0, 255;
    for levels {
        order[it_index] = it_index;
        highest = max(highest, it);
        if it & 1 lowest_odd = min(lowest_odd, it);
    }
    level := highest;
    while level >= lowest_odd {
        i := 0;
        while i < levels.count {
            if levels[i] < level { i += 1; continue; }
            end := i;
            while end < levels.count && levels[end] >= level end += 1;
            // Levels are in the text's order, and what's reversed inside a stretch stays inside it, so the places match.
            a, b := i, end - 1;
            while a < b {
                order[a], order[b] = order[b], order[a];
                a += 1;
                b -= 1;
            }
            i = end;
        }
        level -= 1;
    }
}

#scope_file

MAX_DEPTH :: 125; // BD2

is_isolate_initiator :: (class: Bidi_Class) -> bool { return class == .LRI || class == .RLI || class == .FSI; }

// B, S, WS, ON and the isolate controls: what N1 and N2 resolve.
is_neutral :: (class: Bidi_Class) -> bool {
    if class == {
        case .B; #through;
        case .S; #through;
        case .WS; #through;
        case .ON; #through;
        case .LRI; #through;
        case .RLI; #through;
        case .FSI; #through;
        case .PDI; return true;
    }
    return false;
}

// X9 takes these out of the text. Here they stay out of the sequences, and take the level of what's before them at the end.
is_removed :: (class: Bidi_Class) -> bool {
    if class == {
        case .RLE; #through;
        case .LRE; #through;
        case .RLO; #through;
        case .LRO; #through;
        case .PDF; #through;
        case .BN; return true;
    }
    return false;
}

direction_of :: (level: u8) -> Bidi_Class { return ifx level & 1 then Bidi_Class.R else .L; }

// Numbers count as R for N0 and N1. Everything that's neither gives ON.
strong_type :: (class: Bidi_Class) -> Bidi_Class {
    if class == {
        case .L; return .L;
        case .R; #through;
        case .EN; #through;
        case .AN; return .R;
    }
    return .ON;
}

// BD9. For each isolate initiator the place of its matching PDI, and for each such PDI that of its initiator. The paragraph's
// length for an initiator without one, and -1 for everything else.
find_matches :: (classes: [] Bidi_Class) -> [] int {
    matches := NewArray(classes.count, int, false,, temp);
    open: [..] int;
    open.allocator = temp;
    for class, i: classes {
        matches[i] = -1;
        if is_isolate_initiator(class) {
            matches[i] = classes.count;
            array_add(*open, i);
        } else if class == .PDI && open.count {
            initiator := pop(*open);
            matches[initiator] = i;
            matches[i] = initiator;
        }
    }
    return matches;
}

// P2 and P3 from `from` to the end, or to the PDI that closes what `from` is in (X5c asks for that). What an isolate holds is
// skipped.
first_strong_level :: (classes: [] Bidi_Class, matches: [] int, from: int) -> u8 {
    i := from;
    while i < classes.count {
        class := classes[i];
        if class == {
            case .L; return 0;
            case .R; #through;
            case .AL; return 1;
            case .PDI;
                // One that closes an isolate from before `from`. Those opened since are jumped over.
                if matches[i] >= 0 && matches[i] < from return 0;
        }
        if is_isolate_initiator(class) i = matches[i]; else i += 1;
    }
    return 0;
}

resolve_paragraph :: (codepoints: [] u32, original: [] Bidi_Class, paragraph_level: u8, levels: [] u8) {
    count := original.count;
    matches := find_matches(original);
    // The classes as the rules change them. `original` stays.
    types := NewArray(count, Bidi_Class, false,, temp);
    for original types[it_index] = it;
    set_explicit_levels(original, matches, paragraph_level, types, levels);

    // X10. What X9 leaves, split where the level changes (BD7).
    Level_Run :: struct {
        first, last: int; // In `kept`.
        level: u8; // The explicit one. `levels` gets the final ones while the sequences are gone through.
    }
    kept: [..] int;
    kept.allocator = temp;
    for original if !is_removed(it) array_add(*kept, it_index);
    runs: [..] Level_Run;
    runs.allocator = temp;
    run_starting_at := NewArray(count, int, false,, temp); // By place in the paragraph.
    for place, k: kept {
        if k == 0 || levels[kept[k - 1]] != levels[place] {
            run_starting_at[place] = runs.count;
            array_add(*runs, .{ k, k, levels[place] });
        } else {
            runs[runs.count - 1].last = k;
        }
    }

    // BD13. A run that ends with an isolate initiator goes on in the run that its matching PDI starts.
    sequence: [..] int;
    sequence.allocator = temp;
    for first_run: runs {
        opening := kept[first_run.first];
        if original[opening] == .PDI && matches[opening] >= 0 continue; // part of an earlier one
        sequence.count = 0;
        run_index := it_index;
        while true {
            run := runs[run_index];
            for k: run.first..run.last array_add(*sequence, kept[k]);
            last := kept[run.last];
            if !is_isolate_initiator(original[last]) || matches[last] == count break;
            run_index = run_starting_at[matches[last]];
        }
        // The levels on both sides decide sos and eos, with the paragraph's where there is nothing, or after an unmatched initiator.
        level := first_run.level;
        before := ifx it_index > 0 then runs[it_index - 1].level else paragraph_level;
        after := paragraph_level;
        if run_index + 1 < runs.count && !is_isolate_initiator(original[kept[runs[run_index].last]]) after = runs[run_index + 1].level;
        sos := direction_of(max(level, before));
        eos := direction_of(max(level, after));
        resolve_weak(sequence, types, sos);
        resolve_brackets(sequence, codepoints, original, types, level, sos);
        resolve_neutral(sequence, types, level, sos, eos);
        // I1 and I2.
        for sequence {
            type := types[it];
            if level & 1 {
                if type != .R levels[it] += 1;
            } else {
                if type == .R levels[it] += 1;
                else if type != .L levels[it] += 2;
            }
        }
    }

    // L1, with the paragraph as one line.
    trailing := true;
    i := count;
    while i > 0 {
        i -= 1;
        class := original[i];
        if class == .S || class == .B {
            levels[i] = paragraph_level;
            trailing = true;
        } else if class == .WS || class == .PDI || is_isolate_initiator(class) {
            if trailing levels[i] = paragraph_level;
        } else if !is_removed(class) {
            trailing = false;
        }
    }
    // The removed ones: as what's before them, so that they never split a run.
    previous := paragraph_level;
    for original {
        if is_removed(it) levels[it_index] = previous;
        previous = levels[it_index];
    }
}

// X1 to X8.
set_explicit_levels :: (original: [] Bidi_Class, matches: [] int, paragraph_level: u8, types: [] Bidi_Class, levels: [] u8) {
    Status :: struct {
        level: u8;
        override: Bidi_Class; // .L, .R, or .ON for none.
        isolate: bool;
    }
    stack: [MAX_DEPTH + 2] Status;
    stack[0] = .{ paragraph_level, .ON, false };
    depth := 1;
    overflow_isolates, overflow_embeddings, valid_isolates := 0, 0, 0;

    for class, i: original {
        top := stack[depth - 1];
        if class == {
            case .RLE; #through;
            case .LRE; #through;
            case .RLO; #through;
            case .LRO; // X2 to X5
                right_to_left := class == .RLE || class == .RLO;
                level := next_level(top.level, right_to_left);
                if level <= MAX_DEPTH && !overflow_isolates && !overflow_embeddings {
                    override := Bidi_Class.ON;
                    if class == .RLO override = .R;
                    if class == .LRO override = .L;
                    stack[depth] = .{ level, override, false };
                    depth += 1;
                } else if !overflow_isolates {
                    overflow_embeddings += 1;
                }

            case .RLI; #through;
            case .LRI; #through;
            case .FSI; // X5a to X5c
                levels[i] = top.level;
                if top.override != .ON types[i] = top.override;
                right_to_left := class == .RLI;
                if class == .FSI right_to_left = first_strong_level(original, matches, i + 1) == 1;
                level := next_level(top.level, right_to_left);
                if level <= MAX_DEPTH && !overflow_isolates && !overflow_embeddings {
                    valid_isolates += 1;
                    stack[depth] = .{ level, .ON, true };
                    depth += 1;
                } else {
                    overflow_isolates += 1;
                }

            case .PDI; // X6a
                if overflow_isolates {
                    overflow_isolates -= 1;
                } else if valid_isolates {
                    overflow_embeddings = 0;
                    while !stack[depth - 1].isolate depth -= 1;
                    depth -= 1;
                    valid_isolates -= 1;
                }
                levels[i] = stack[depth - 1].level;
                if stack[depth - 1].override != .ON types[i] = stack[depth - 1].override;

            case .PDF; // X7
                if overflow_isolates {
                } else if overflow_embeddings {
                    overflow_embeddings -= 1;
                } else if !top.isolate && depth >= 2 {
                    depth -= 1;
                }

            case .B; levels[i] = paragraph_level; // X8
            case .BN;

            case; // X6
                levels[i] = top.level;
                if top.override != .ON types[i] = top.override;
        }
    }
}

// The least odd or even level above this one.
next_level :: (level: u8, right_to_left: bool) -> u8 {
    if right_to_left return (level + 1) | 1;
    return (level + 2) & 0xFE;
}

// W1 to W7.
resolve_weak :: (sequence: [] int, types: [] Bidi_Class, sos: Bidi_Class) {
    // W1, W2 and W3, which look back only. `strong` is the last L, R or AL.
    previous, strong := sos, sos;
    for sequence {
        type := types[it];
        if type == .NSM {
            type = previous;
            if is_isolate_initiator(previous) || previous == .PDI type = .ON;
        }
        previous = type; // what W1 gives, for a mark after this one
        if type == .L || type == .R || type == .AL strong = type;
        if type == .EN && strong == .AL type = .AN;
        types[it] = type;
    }
    for sequence if types[it] == .AL types[it] = .R;

    // W4. Only ever between two numbers, which this doesn't change, so one after another is right.
    for k: 1..sequence.count - 2 {
        type := types[sequence[k]];
        if type != .ES && type != .CS continue;
        before, after := types[sequence[k - 1]], types[sequence[k + 1]];
        if before != after continue;
        if before == .EN || (before == .AN && type == .CS) types[sequence[k]] = before;
    }

    // W5 and W6.
    k := 0;
    while k < sequence.count {
        type := types[sequence[k]];
        if type == .ES || type == .CS types[sequence[k]] = .ON;
        if type != .ET { k += 1; continue; }
        end := k;
        while end < sequence.count && types[sequence[end]] == .ET end += 1;
        number := false;
        if k > 0 number = types[sequence[k - 1]] == .EN;
        if end < sequence.count && types[sequence[end]] == .EN number = true;
        for j: k..end - 1 types[sequence[j]] = ifx number then Bidi_Class.EN else .ON;
        k = end;
    }

    // W7.
    strong = sos;
    for sequence {
        type := types[it];
        if type == .L || type == .R strong = type;
        if type == .EN && strong == .L types[it] = .L;
    }
}

Bracket_Pair :: struct {
    open, close: int; // In the sequence.
}

// BD16: the pairs, in the order of their opening brackets. None at all when brackets are more than 63 deep.
find_bracket_pairs :: (sequence: [] int, codepoints: [] u32, types: [] Bidi_Class) -> [] Bracket_Pair {
    Open_Bracket :: struct {
        key: u32;
        pair: int; // In `pairs`, where each opening bracket takes its place at once, so that they need no sorting.
    }
    stack: [63] Open_Bracket;
    depth := 0;
    pairs: [..] Bracket_Pair;
    pairs.allocator = temp;
    for place, k: sequence {
        if types[place] != .ON continue; // BD14 and BD15: an override makes it something else
        bracket := find_bracket(codepoints[place]);
        if !bracket continue;
        if bracket.opens {
            if depth == stack.count return .[];
            stack[depth] = .{ bracket.key, pairs.count };
            depth += 1;
            array_add(*pairs, .{ k, -1 });
            continue;
        }
        d := depth;
        while d > 0 {
            d -= 1;
            if stack[d].key != bracket.key continue;
            pairs[stack[d].pair].close = k;
            depth = d;
            break;
        }
    }
    // Those without a closing one aren't pairs.
    found := 0;
    for pairs {
        if it.close < 0 continue;
        pairs[found] = it;
        found += 1;
    }
    pairs.count = found;
    return pairs;
}

find_bracket :: (codepoint: u32) -> *Bidi_Bracket {
    if codepoint < BIDI_BRACKETS[0].codepoint return null;
    low, high := 0, BIDI_BRACKETS.count - 1;
    while low < high {
        middle := (low + high + 1) / 2;
        if BIDI_BRACKETS[middle].codepoint <= codepoint low = middle; else high = middle - 1;
    }
    if BIDI_BRACKETS[low].codepoint != codepoint return null;
    return *BIDI_BRACKETS[low];
}

// N0.
resolve_brackets :: (sequence: [] int, codepoints: [] u32, original: [] Bidi_Class, types: [] Bidi_Class, level: u8, sos: Bidi_Class) {
    pairs := find_bracket_pairs(sequence, codepoints, types);
    if !pairs.count return;
    embedding := direction_of(level);
    // The last strong type before the pair at hand. The pairs come in the order of their opening brackets, so this only moves forward.
    context_type, context_end := sos, 0;
    for pair: pairs {
        while context_end < pair.open {
            type := strong_type(types[sequence[context_end]]);
            if type != .ON context_type = type;
            context_end += 1;
        }
        found := Bidi_Class.ON;
        for k: pair.open + 1..pair.close - 1 {
            type := strong_type(types[sequence[k]]);
            if type == .ON continue;
            found = type;
            if type == embedding break;
        }
        if found == .ON continue;                       // N0 d
        if found != embedding found = context_type;     // N0 c: either way, what's before the pair
        for k: int.[pair.open, pair.close] {
            types[sequence[k]] = found;
            // Marks on a bracket go with it.
            after := k + 1;
            while after < sequence.count && original[sequence[after]] == .NSM {
                types[sequence[after]] = found;
                after += 1;
            }
        }
    }
}

// N1 and N2.
resolve_neutral :: (sequence: [] int, types: [] Bidi_Class, level: u8, sos: Bidi_Class, eos: Bidi_Class) {
    before := sos;
    k := 0;
    while k < sequence.count {
        type := types[sequence[k]];
        if !is_neutral(type) {
            before = strong_type(type);
            k += 1;
            continue;
        }
        end := k;
        while end < sequence.count && is_neutral(types[sequence[end]]) end += 1;
        after := ifx end < sequence.count then strong_type(types[sequence[end]]) else eos;
        resolved := ifx before == after then before else direction_of(level);
        for j: k..end - 1 types[sequence[j]] = resolved;
        k = end;
    }
}

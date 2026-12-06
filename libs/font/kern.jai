// Pair kerning: GPOS pair adjustment (lookup type 2, formats 1 and 2, directly or through extension lookups, type 9)
// from the lookups of every 'kern' feature, or, for a font without them, the 'kern' table's format 0 subtables.
// Spec: OpenType 1.9.1, "GPOS" (lookup types 2 and 9), "OpenType Layout Common Table Formats" (coverage and class
// definition tables) and "kern".

// The horizontal adjustment between glyphs `left` and `right`, in font units, added to `left`'s advance: negative
// brings them closer. This is pair kerning only, by itself: a shaper applies it in context, skipping marks.
kerning :: (face: *Font_Face, left: u32, right: u32) -> int {
    if face.kern_lookup_count return gpos_kerning(face, left, right);
    if face.kern return kern_table_kerning(face, left, right);
    return 0;
} @UseResult

#scope_module

TAG_KERN :: #run make_tag("kern");

// Collects the lookups that the 'kern' features use, in lookup order, so each pair needs no walk of the lists.
find_kern_lookups :: (face: *Font_Face) {
    face.kern_lookup_count = 0;
    if !face.gpos || face.gpos_length < 10 return;
    d := face.data;
    g := face.gpos;
    if font_u16(d, g) != 1 return;
    features := g + cast(int) font_u16(d, g + 6);
    lookups := g + cast(int) font_u16(d, g + 8);
    lookup_count := cast(int) font_u16(d, lookups);
    used: [FONT_MAX_KERN_LOOKUPS] u16;
    n := 0;
    feature_count := cast(int) font_u16(d, features);
    for i: 0..feature_count - 1 {
        record := features + 2 + 6 * i;
        if font_u32(d, record) != TAG_KERN continue;
        feature := features + cast(int) font_u16(d, record + 4);
        count := cast(int) font_u16(d, feature + 2);
        for j: 0..count - 1 {
            index := cast(u16) font_u16(d, feature + 4 + 2 * j);
            if index >= lookup_count continue;
            seen := false;
            for k: 0..n - 1 if used[k] == index seen = true;
            if !seen && n < FONT_MAX_KERN_LOOKUPS {
                used[n] = index;
                n += 1;
            }
        }
    }
    // Lookups apply in the order of the lookup list.
    for i: 1..n - 1 {
        j := i;
        while j > 0 && used[j - 1] > used[j] {
            used[j - 1], used[j] = used[j], used[j - 1];
            j -= 1;
        }
    }
    face.kern_lookups = used;
    face.kern_lookup_count = n;
}

gpos_kerning :: (face: *Font_Face, left: u32, right: u32) -> int {
    d := face.data;
    g := face.gpos;
    lookups := g + cast(int) font_u16(d, g + 8);
    total := 0;
    for i: 0..face.kern_lookup_count - 1 {
        lookup := lookups + cast(int) font_u16(d, lookups + 2 + 2 * cast(int) face.kern_lookups[i]);
        type := font_u16(d, lookup);
        count := cast(int) font_u16(d, lookup + 4);
        for j: 0..count - 1 {
            sub := lookup + cast(int) font_u16(d, lookup + 6 + 2 * j);
            sub_type := type;
            if type == 9 {
                // Extension: format 1, the real type, and a 32-bit offset from the extension subtable.
                sub_type = font_u16(d, sub + 2);
                sub += cast(int) font_u32(d, sub + 4);
            }
            if sub_type != 2 continue;
            value, applied := pair_adjustment(d, sub, left, right);
            if applied {
                total += value;
                break;
            } // the first subtable that applies is the lookup's result
        }
    }
    return total;
}

// A PairPos subtable's x advance adjustment for the pair, and whether the subtable applies to it.
pair_adjustment :: (d: string, sub: int, left: u32, right: u32) -> int, bool {
    format := font_u16(d, sub);
    coverage_index := coverage(d, sub + cast(int) font_u16(d, sub + 2), left);
    if coverage_index < 0 return 0, false;
    format1 := font_u16(d, sub + 4);
    format2 := font_u16(d, sub + 6);
    size1 := 2 * value_record_fields(format1);
    size2 := 2 * value_record_fields(format2);
    // The x advance is after the x and y placements, if they're there.
    X_ADVANCE :: 0x0004;
    advance_at := 2 * value_record_fields(format1 & 0x0003);
    if format == 1 {
        set_count := cast(int) font_u16(d, sub + 8);
        if coverage_index >= set_count return 0, false;
        set := sub + cast(int) font_u16(d, sub + 10 + 2 * coverage_index);
        n := cast(int) font_u16(d, set);
        record_size := 2 + size1 + size2;
        lo, hi := 0, n;
        while lo < hi {
            mid := (lo + hi) / 2;
            second := font_u16(d, set + 2 + record_size * mid);
            if second == right {
                if !(format1 & X_ADVANCE) return 0, true;
                return font_s16(d, set + 2 + record_size * mid + 2 + advance_at), true;
            }
            if second < right lo = mid + 1;
            else hi = mid;
        }
        return 0, false;
    } else if format == 2 {
        class1 := class_of(d, sub + cast(int) font_u16(d, sub + 8), left);
        class2 := class_of(d, sub + cast(int) font_u16(d, sub + 10), right);
        class1_count := cast(int) font_u16(d, sub + 12);
        class2_count := cast(int) font_u16(d, sub + 14);
        if class1 >= class1_count || class2 >= class2_count return 0, false;
        if !(format1 & X_ADVANCE) return 0, true;
        record := sub + 16 + (class1 * class2_count + class2) * (size1 + size2);
        return font_s16(d, record + advance_at), true;
    }
    return 0, false;
}

value_record_fields :: (format: u32) -> int #no_context {
    n := 0;
    for 0..7 if format & ((cast(u32) 1) << it) n += 1;
    return n;
}

// The glyph's index in a coverage table, or -1.
coverage :: (d: string, table: int, glyph: u32) -> int {
    format := font_u16(d, table);
    count := cast(int) font_u16(d, table + 2);
    lo, hi := 0, count;
    if format == 1 {
        while lo < hi {
            mid := (lo + hi) / 2;
            g := font_u16(d, table + 4 + 2 * mid);
            if g == glyph return mid;
            if g < glyph lo = mid + 1;
            else hi = mid;
        }
    } else if format == 2 {
        while lo < hi {
            mid := (lo + hi) / 2;
            r := table + 4 + 6 * mid;
            if glyph < font_u16(d, r) hi = mid;
            else if glyph > font_u16(d, r + 2) lo = mid + 1;
            else return cast(int) font_u16(d, r + 4) + cast(int) (glyph - font_u16(d, r));
        }
    }
    return -1;
}

// The glyph's class in a class definition table: 0 for a glyph it doesn't list.
class_of :: (d: string, table: int, glyph: u32) -> int {
    format := font_u16(d, table);
    if format == 1 {
        start := font_u16(d, table + 2);
        count := font_u16(d, table + 4);
        if glyph < start || glyph >= start + count return 0;
        return cast(int) font_u16(d, table + 6 + 2 * cast(int) (glyph - start));
    } else if format == 2 {
        lo, hi := 0, cast(int) font_u16(d, table + 2);
        while lo < hi {
            mid := (lo + hi) / 2;
            r := table + 4 + 6 * mid;
            if glyph < font_u16(d, r) hi = mid;
            else if glyph > font_u16(d, r + 2) lo = mid + 1;
            else return cast(int) font_u16(d, r + 4);
        }
    }
    return 0;
}

// The 'kern' table, version 0 (Microsoft's): the horizontal format 0 subtables, summed.
kern_table_kerning :: (face: *Font_Face, left: u32, right: u32) -> int {
    d := face.data;
    k := face.kern;
    end := k + face.kern_length;
    if font_u16(d, k) != 0 return 0; // Apple's version 1 tables aren't read
    count := cast(int) font_u16(d, k + 2);
    sub := k + 4;
    total := 0;
    key := (left << 16) | right;
    for 0..count - 1 {
        if sub + 6 > end break;
        length := cast(int) font_u16(d, sub + 2);
        cover := font_u16(d, sub + 4);
        HORIZONTAL :: 0x01;
        MINIMUM :: 0x02;
        CROSS_STREAM :: 0x04;
        OVERRIDE :: 0x08;
        format := cover >> 8;
        if format == 0 && (cover & HORIZONTAL) && !(cover & (MINIMUM | CROSS_STREAM)) {
            n := cast(int) font_u16(d, sub + 6);
            pairs := sub + 14;
            lo, hi := 0, n;
            while lo < hi {
                mid := (lo + hi) / 2;
                p := pairs + 6 * mid;
                if p + 6 > end break;
                pair := font_u32(d, p);
                if pair == key {
                    v := font_s16(d, p + 4);
                    if cover & OVERRIDE total = v;
                    else total += v;
                    break;
                }
                if pair < key lo = mid + 1;
                else hi = mid;
            }
        }
        if length < 6 break;
        sub += length;
    }
    return total;
}

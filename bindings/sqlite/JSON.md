# JSON in the ORM

Members of a model that are stored as JSON. For the rest of the ORM, see [ORM.md](ORM.md).

## JSON columns

A `@json` member is stored as JSON text in one column, with an `@json(...)` note of its own on any member inside it:

```jai,ignore
Mode  :: enum u8 { LIGHT; DARK; }
Prefs :: struct @json(rename_all=camelCase) {
    font_size: int = 12;                // "fontSize"
    mode: Mode;                         // "DARK"
    theme: string = "plain"; @json(default,alias=skin)
    tags: [] string;         @json(skip_serializing_if=empty)
    cache: string;           @json(skip)
}

Profile :: struct @table(profiles) {
    id:     s64;                 @primary_key
    prefs:  Prefs;               @json
    backup: Orm_Nullable(Prefs); @json
    sizes:  [] int;              @json
}
```

It stores structs, with everything in them, fixed arrays, `[] T`, `[..] T`, strings, integers, `float32`, `float64`, `bool`, enums by name, `enum_flags` by number, and a `#type,distinct` as its base. A `using` member is an object under its own name, and an `Orm_Nullable` inside the JSON is an object with `value` and `has_value`. A [`Table(string, T)`](#tables-in-json) is an object, and an [`Orm_Json`](#json-of-any-shape) is any JSON. Pointers, procedures, `Any`, `Type`, unions, tables with other keys, 128-bit integers and `Apollo_Time` stop the build, with the member's name.

| Note | On | Meaning |
|---|---|---|
| `@json(rename=x)` | member | Its key. Quote a name with a comma or a space, as a JSON string: `rename="a, b"`. For the official compiler, write each space as `\u0020`: a note ends at a space there |
| `@json(alias=x)` | member | One more key to read it from. Repeatable |
| `@json(default)` | member, struct | May be missing, and then keeps its initializer. Without it, a missing key is an error, so give it to a member you add to a struct that's already stored |
| `@json(skip)`, `skip_serializing`, `skip_deserializing` | member | Left out both ways, when writing, or when reading |
| `@json(skip_serializing_if=empty)`, `=zero`, `=null` | member | Left out when it's an empty string, array or table, a zero, or an `Orm_Json` that is null, and reads back as that. A filter sees NULL |
| `@json(as_number)` | enum member, or array or table of them | Stored as the number |
| `@json(rename_all=rule)` | enum member, or array or table of them | The case of the enum's names: `DARK_MODE` as `dark-mode` with `kebab-case`. If two get the same name, the build stops. The rules are those below |
| `@json(flatten)` | struct member | Its members go into the object around it |
| `@json(rename_all=rule)` | struct | `camelCase`, `snake_case`, `kebab-case`, `PascalCase`, `SCREAMING_SNAKE_CASE`, `SCREAMING-KEBAB-CASE`, `lowercase` or `UPPERCASE` |
| `@json(deny_unknown_fields)` | struct | An unknown key is an error. Otherwise it's passed over |
| `@json(transparent)` | struct with one member | Stored as that member, without an object. So it has no other option, and its member none about a key |

Options combine with commas. An option that isn't in the table, or that is for another kind of member, stops the build. `@json` on the column itself takes none.

- **What can't be read is an error** that names the place: `profiles.prefs: the JSON could not be read as a Prefs: prefs.fontSize: expected an integer, not a string (at byte 12)`. Reading is strict: no comments, trailing commas or bad UTF-8, no key of the struct twice, and at most 256 levels. Keys the struct doesn't have are passed over, repeated or not, unless it's `deny_unknown_fields`.
- **Every finite float comes back to the bit,** except that `skip_serializing_if=zero` leaves out -0 too, which reads back as 0. NaN is stored as `null`, and `null` reads as NaN where a float belongs. JSON has no infinity, so storing one is an error.
- **In a filter, a value inside the JSON is compared as it's stored there:** an enum by the name its note gives it, and an `Orm_Id` by its key. A column that is one number, text, bool or enum, such as `count: u8; @json`, is that value wherever it stands in a filter, an order or a `select_value`. A larger one can't be compared or ordered whole, and `select_value(db, string, T, #code it.prefs)` gives its JSON text. In `sql("...")`, `%(it.count)` is the column, so its JSON text.
- **A `float32` inside JSON is stored as its shortest decimal, such as 0.1,** where a `float32` column has 0.10000000149011612. So a filter compares it with a `float32`, whole numbers of at most 16 bits, and literals that are one, and with nothing else: not with a `float64`, nor with a column that isn't a `float32` inside JSON too. `it.prefs.scale * 2` and sums count with the decimals.
- **A `u64` inside JSON keeps all its values, but SQLite has no integers of 2^63 or more,** so a filter that could find the wrong rows doesn't compile: a `u64` parameter or list, a literal or a constant of 2^63 or more, two `u64` with each other, counting with one, as in `it.prefs.size + 1` or `it.prefs.size & 2`, ordering by one, `min` and `max`, and `enum_flags`, or an enum with `as_number`, with a value of 2^63 or more. Compare with an `s64`, as in `it.prefs.size > cast(s64) size`, which is right whatever is stored.
- **`update_where` and the `set` of an `upsert` store a whole `@json` column as JSON,** from a value in your code or another `@json` column of the same type. To change a part of it in place, use `sql("json_set(...)")`.
- **What's in a union,** which only a `skip` member can be, is neither copied with the row nor freed.
- **Bytes in a string that aren't UTF-8** are stored as U+FFFD, since JSON can't hold them. Use a `[] u8` column for those.

## JSON of any shape

An `Orm_Json` holds whatever JSON is there, as a `@json` column or anywhere inside one. Its zero value is `null`. In an update, what it holds can be given to a column, as in `it.small = it.data.n`: a value that the member can't hold is an error, and for a blob or a codec the build stops. `it.data = it.data.part` stores that part. **A filter or an update can't count with it:** `it.data.n + 1`, `abs`, `sum` and the like stop the build, as it may hold a text, and SQLite counts with one as 0. Read the rows and count in your code, or keep the number in a `@json` struct or a column of its own.

```jai,ignore
Event :: struct @table(events) {
    id:   s64;      @primary_key
    data: Orm_Json; @json
}

event := find(db, Event, 1);
defer free_row(*event);                             // Frees everything in it.
name := json_find(*event.data, "user.name");        // Null if it isn't there.
if name print("%\n", name.text);
json_put(*event.data, "user.city", "London");
update(db, event);

rows := select(db, Event, #code it.data.user.city == "London" && it.data.tags[0] != null);
```

It's a struct to look at and change: `kind` (`.NULL`, `.BOOL`, `.NUMBER`, `.STRING`, `.ARRAY` or `.OBJECT`), `boolean`, `text` (a string, or a number's digits), and `items`, an array's items or an object's members, each with its `key`. So `for event.data.items print("% ", it.key);` lists the keys. These do the rest:

| Example | What it does |
|---|---|
| `data, problem := parse_json("{\"tries\": 2}");` | JSON text as a value. `problem` is "", or says what's wrong and where |
| `data := make_json(prefs);` | Anything a `@json` member can be as a value: a string, a number, a struct. A constant of 2^63 or more needs its type: `make_json(cast(u64) TOP)` |
| `text := json_to_string(data);` | Its JSON text, in temporary storage |
| `item := json_find(*data, "windows[2].title");` | A pointer to what's there, to read or change, or null. Quote a key with anything but letters, digits and underscores, as JSON does: `"\"my key\".size"` |
| `tries, problem := json_as(item.*, int);` | A value as a type of your own, by the rules and notes above |
| `problem := json_put(*data, "user.city", "London");` | Puts anything `make_json` takes, or an `Orm_Json`, there, and frees what was. Makes the objects on the way. An index one past the end adds to an array |
| `was_there := json_drop(*data, "user.city");` | Takes a member or an item out, and frees it |

- **It's owned like the rest of a row.** `free_row(*event)` frees what's in it, and in an `each` it's borrowed. What `parse_json`, `make_json` and `json_as` return is yours: `free_row(*data)` frees that too, or write `parse_json(text,, temp)`. `json_put` copies what it's given, and allocates where the value is. If you change the members yourself, what you put there has to come from the same allocator as the rest.
- **What was stored stays as it was:** the order of the keys, the same key twice, and the digits of every number, so `1.50` stays `1.50` and an integer of any length is kept. `json_find` and filters take the first of two members with the same key. Only spaces and the way a string is escaped can change.
- **In a filter, write the path as if it were a struct,** with brackets for an item or a key that isn't a name: `it.data.tags[0]`, `it.data["my key"]`. The key or index has to be written there. What's found has no type, so it's compared as it's stored, and 5 isn't equal to `"5"`. It compares with numbers, text and bools, as SQLite has them: `true` is 1 and `false` is 0, so `it.data.on == true` also finds the number 1. An array or an object is its text, so `[1,2]` is equal to the string `"[1,2]"`. Any text is greater than any number, so `it.data.size > 5` finds every string there too: add `it.data.size < ""` to leave them out. `== null` is for a JSON null and for nothing there at all. A `u64` can't be compared, as above, and an integer of 2^63 or more that is stored there counts as the nearest float, so don't use `&` or `%` where there may be one.

## Tables in JSON

A `Table(string, T)` from the `Hash_Table` module is an object with its keys, for any `T` that could be a `@json` member, another table too:

```jai,ignore
#import "Hash_Table";

Service :: struct @table(services) {
    id:     s64;                @primary_key
    limits: Table(string, int); @json
}

service := find(db, Service, 1);
defer free_row(*service);                                // Frees the table, its keys and its values.
table_set(*service.limits, copy_string("memory"), 512);  // `free_row` will free the key, so it needs one of its own.
update(db, service);

rows := select(db, Service, #code it.limits["cpu"] > 3);
```

- **The keys are stored in the order of their bytes,** so the same content is always the same text. Jacket's own JSON module writes them in the order they happen to have in memory, which depends on the table's size and what went in first. A row that it wrote reads the same, but its text may change the next time it's stored. Reading and filters don't depend on the order.
- **A key has to be UTF-8,** or the row isn't stored: JSON has no form for other bytes, and two such keys would become one.
- **Of two members with the same key, the last one counts** when a row is read. A filter finds the first. A table is stored with each key once, so only JSON from elsewhere can have two.
- **`table_remove` doesn't free the key or the value it takes out,** and `table_set` on a key that's there doesn't free the old value, or the key you gave it. That's how the module works, so free those yourself where they're strings or hold any.
- **A table made by hand** is freed with the module's `deinit`, or with `free_row` if its keys and values are all allocated.

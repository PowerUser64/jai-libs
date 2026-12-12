# Changes to kbtextshape

Only what can break a program, newest first. Versions are those of the packages.

## 2.33-2

**What was wrong up to 2.33-1:**

- **Memory:** with some valid text, kb_text_shape wrote past a buffer while it looked for breaks. In the linux-x64 package, with the texts we tried, that changed only its own state, and the last boundary was missing. Another build of the same code wrote outside it, further away the longer the text. So treat it as memory corruption that a text can cause. No crash of a package is known.
- **Emoji:** 1,555 of the 5,225 emoji of Unicode 17 got a break inside.
- **Directions:** brackets, punctuation and spaces between left-to-right and right-to-left text often got the wrong one, in 35,673 of the 91,605 of Unicode's hard test cases that have no explicit controls. Explicit controls were ignored.
- **An explicit `script` with several fonts** didn't choose between them, so characters could be missing.
- **A script that goes on for more than 32767 bytes** without a line break lost its start.

### Texts can come out differently

- Text that mixes directions, or has right-to-left letters and punctuation, splits into other runs. Brackets, punctuation and spaces between the directions, or at the end, can have another direction, and brackets that turn around have the other glyph.
- `find_breaks` no longer lets a line break inside an emoji, or before a closing quotation mark at the end of a text.
- If you placed the runs by `direction`, use `visual_order`.
- `find_breaks` gives a `.DIRECTION` break at the start of every paragraph, and its `direction` is never `.DONT_KNOW`: text without letters is left to right, as Unicode says.
- A run of a text with right-to-left characters that has no direction of its own is never `.DONT_KNOW` either.
- `Glyph_Run` has a new last member, `level`, and `Shaper` has two. Programs that name members compile as before.

### In the raw C API

**Allocators.** The raw module declared every `Allocator` parameter and field as `*C.allocator_function`, a pointer to a procedure variable, where C has a function pointer. They're now `C.allocator_function`. If you pass an allocator to `C`:

- Variables, fields and parameters of yours declared as `*C.allocator_function` become `C.allocator_function`, or they no longer compile.
- Code that passed `*my_allocator_variable` has to pass `my_allocator_variable`.
- Code that passed `xx my_allocator` still compiles. Drop the `xx`, so that the compiler checks the procedure's type.

The allocator procedure itself doesn't change: none of its parameters is a callback. Nor does code that passes `null`, or uses only this module's own procedures.

**The size of `C.break_state`.** It has room for 32 breaks instead of 8, so it's 1552 bytes instead of 1072. The archive and the module have to be of the same version, as always. Nothing to change in your program unless it stores the state's size or bytes.

**One name.** The feature tag `case` is `._case` in the raw module, because `case` is a reserved word that the official Jai compiler doesn't take as a name. C's own name, `.KBTS_FEATURE_TAG_case`, works as before. Either prints `_case`. The features you give to this module's own procedures are text, such as `"case"`, and don't change.

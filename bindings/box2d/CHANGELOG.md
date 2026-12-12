# Changes to box2d

Only what can break a program, newest first. Versions are those of the packages.

## After 3.2.0-1

`use_context_logger` is `use_box2d_context_logger`, because other libraries here had a procedure of that name too.

**Callbacks in the raw C API, `box2d/c`.** Their parameters, and four fields of `WorldDef`, were declared as pointers to a procedure variable (`*C.OverlapResultCallbackFcn`), where C has a procedure pointer. **Passing a pointer to a variable, as that asked for, crashed.** They're now `C.OverlapResultCallbackFcn` and so on. If you use them:

| Your code | Now |
|---|---|
| A procedure for `enqueueTask` with `task: *C.TaskCallbackFcn` | `task: C.TaskCallbackFcn`, and call it without a cast: `task(task_context);` |
| Variables, fields and parameters declared as `*C.SomeCallbackFcn` | `C.SomeCallbackFcn` |
| `*my_callback_variable` | `my_callback_variable` |
| `xx my_callback` | `my_callback`. The old form compiles, but hides a procedure of the wrong type |

This module's own procedures don't change for this.

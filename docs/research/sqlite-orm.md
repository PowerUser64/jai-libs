# An ORM layer for the SQLite binding: research and feature list

A builder should be able to work from this document alone. It says what to build, in what order, what the Jai API looks like, and which language features actually work in Jacket.

**Claim tags**

- **[V eNN]**: verified. Compiled and ran natively on both toolchains (release v0.44.0 and the checkout), unless noted. `eNN` is the experiment in `/projects/jai-bindings/.scratch/sqlite-orm/`; negative cases are `nNN`.
- **[R]**: read in docs or source, not run. Pages for other ORMs were read through a summarizing fetcher, so check the wording before quoting them.
- **[P]**: proposed. A design that has not been compiled in this exact form.

Rerun an experiment with `cd /projects/jai-bindings/.scratch/sqlite-orm && ./run.sh e10_model`. Logs are in `out/<name>.{rel,chk}.log`.

**Licensing rules for the builder**

- rezich/SQLite has no license. Copy nothing from it.
- Jacket's `stdlib/Extensions/Postgres/orm.jai` is AGPLv3 with a runtime exception. That exception covers compiling against it, not pasting it into this repo. Learn from it and write your own code. (Since this was written, Jacket's `stdlib/LICENSE.md` also offers the stdlib under MIT or Apache-2.0, at your option, except files with their own terms.)
- `orm_proto.jai` in the scratch folder is a throwaway proof. I wrote its expression walker right after reading `orm.jai`, and the operator table is close to it. Do not lift the prototype either: write the walker fresh from the description in M5.

---

## 1. Summary

Jai can do what TypeScript and C++ ORMs need code generators or heavy templates for. Four results shape the design:

1. **`#code it.age > min && like(it.email, pat)` works and is fully type-checked.** A compile-time walker turns it into constant SQL with bound parameters. A second copy of the expression is inserted into run-time-dead code, so the compiler itself rejects `it.agee` and `it.age > "x"` [V e10, n1, n2].
2. **Real SQLite can run at compile time.** `#run` cannot call the static archive, but it can `dlopen` a shared build of the same code, prepare every query against the DDL generated from the models, and fail the build at the call site. The final binary gains no dependency [V e06, e38].
3. **Compile cost is modest if macros stay thin.** 200 models and 1,400 call sites compile in 2.7 s against 0.23 s for raw SQL. Binaries grow by about 17 KB per model over the raw-SQL program with the same statements [V scale].
4. **The N+1 risk on SQLite is smaller than ORM folklore says.** It costs about 3x, not orders of magnitude [V e27], and SQLite's own docs say it is not a problem [R](https://www.sqlite.org/np1queryprob.html). Even so, no field access ever runs SQL.

The layer is a new module folder, `sqlite/orm/`, imported with `#import "sqlite/orm"`. The existing `sqlite` module keeps working unchanged, and users can drop to raw SQL at any point.

---

## 2. Surveyed libraries

| Library | Schema source | Query safety | Relations | Migrations on SQLite | Main complaints |
|---|---|---|---|---|---|
| **Drizzle** | TS table builders; types inferred | compile-time inference | one statement; SQLite nests through `json_group_array` subqueries | snapshot diff; `__new_` table rebuild; rename prompts | IDE slowness at 40 tables (#800); child rows cascade-deleted by rebuilds (#4938, #6621); `undefined` filters (#5636) |
| **Prisma 7** | own DSL plus generator | generated client; `$queryRaw<T>` unverified | `join` or `query` strategy; joins not listed for SQLite | shadow DB replay; checksums; drift detection | type-instantiation growth (#29011); generation time; `undefined` turning `deleteMany` into delete-all |
| **Kysely** | TS interface, usually generated | builder only, "not an ORM" | explicit `jsonArrayFrom` | hand-written up/down | TS2589 instantiation limits |
| **TypeORM** | decorators | weaker | eager flags, lazy `Promise` | `synchronize` (unsafe in production) or generated | same cascade loss (#9770); lazy-relation bugs |
| **SQLAlchemy 2** | `Mapped[]` classes | runtime, plus type stubs | lazy by default; `selectinload`, `joinedload`, `raiseload` | Alembic batch mode; renames not detected | silent N+1 by default |
| **SQLModel** | one class for Pydantic and SQLAlchemy | partial | through SQLAlchemy | none built in | `table=True` skips validation (#52) |
| **sqlite_orm** (C++) | `make_table` with member pointers; reflection `make_table<T>()` merged Aug 2026 (#1492) | expression templates | none | `sync_schema` can drop data; `sync_schema_simulate` for dry runs | compile times (#499); huge storage types |
| **sqlpp11/23** | DDL plus `ddl2cpp` | expression templates | manual joins | none | generator step; dynamic queries less checked in sqlpp11 |
| **ODB** | `#pragma db` plus GCC plugin | generated | lazy pointers; eager default causes N+1 | versioned model with pre/post steps | needs a GCC host and plugin |
| **SOCI** | `type_conversion` | SQL strings | none | none | NULL without an indicator throws |
| **Diesel** | `table!` / `print-schema` | trait bounds | explicit `belonging_to` + `grouped_by`, two queries | up/down SQL, `embed_migrations!` | large errors; compile time grows with column-count features (#2480) |
| **SeaORM** | derive or generated entities | builder | lazy, join or batched loader | Rust up/down; no atomic migration on SQLite | not investigated |
| **sqlx** | none; live database | SQL checked at build time | manual | plain SQL files | needs a DB or a cache at build time; slow macro builds (#1598); nullability guesses fail at run time |

All of this is [R]. Sources are in [Appendix A](#appendix-a-sources).

### Lessons taken

- **The struct is the one source of truth** (Drizzle, reflected `make_table`). Notes hold only what the type cannot say.
- **One column descriptor drives DDL, binding and decoding.**
- **Relations are explicit batch loads** (Diesel's `belonging_to` + `grouped_by`, SQLAlchemy's `selectinload`).
- **Check real SQL with real SQLite at build time, without a server** (sqlx's idea, without its costs). sqlx's maintainers rightly refuse to re-parse SQL themselves, and so do we.
- **Filters that would touch every row must say so** (Prisma and Drizzle's `undefined` traps).
- **Rebuilds follow SQLite's 12 steps exactly**, because the FK cascade bug hit Drizzle and TypeORM. We reproduced it [V e28].
- **Renames are declared, never inferred** (Alembic can't detect them; Prisma 8's explicit `--rename` is the better design, though still a pre-release RC).
- **Migration checksums and drift checks** (Prisma). `:memory:` is a free shadow database.
- **Per-connection LRU statement cache that skips unbounded SQL** (sqlx, Diesel's source; Python's `sqlite3` caches 128).
- **Reject silent NULL-to-zero** (sqlpp23 moved away from it; ODB and sqlpp11 show why).
- **Own your error messages** (Diesel and sqlite_orm show the cost of not doing so).

### Lessons rejected

- Lazy loading on field access, and global eager flags (TypeORM, SQLAlchemy default, `@autofetch`).
- Auto-sync at startup that can destroy data (`synchronize`, `sync_schema`).
- External generators or plugins (Prisma, ODB, `ddl2cpp`).
- Unchecked result generics over raw SQL (`$queryRaw<T>`).
- A DSL that tries to cover all of SQL (sqlite_orm #1543). We cover common filters and point everything else at checked raw SQL.
- A mandatory identity map or object cache (ODB sessions, rezich's `Cached(T)`).
- Designs around Prisma 8, until it is final.
- A build that needs a running database.

---

## 3. rezich/SQLite, in my own words

**Code must not be copied.** It targets a compiler beta from years ago, and its own README says it is untested.

| Idea | Assessment |
|---|---|
| Connection in `context` so calls omit the handle | Pleasant but hides which connection runs. Keep as an opt-in add-on (L1), not the default. |
| An `exec` macro taking a `Code` block per row | Clever, but `for` over a typed result reads better. Not taken. |
| `exec_row`/`exec_rows`/`exec_value` by `T` | Our `query_*` already does this. |
| Checking result column names against members at run time | Good idea. We do it at compile time (S3) and at first prepare. |
| Models embed a base struct (`using #as model: Model`) carrying `id`, `created`, `modified` | Convenient, but it forces column names and types on everyone. Offer an optional `Timestamps` struct through `using` instead. |
| `Cached(T)`: FK holding an id plus a pointer, with a null check, `==` and an `operator ||` taking a `Code` fallback | The typed FK is the good part, and we keep it as `Id(T)`. The pointer and global cache are not taken. |
| A table per model in `context`, generated by the metaprogram | An identity map: stale data, unbounded memory, and a surprising `reset_model_cache`. Rejected. |
| `@autofetch` | Hidden queries on load, with circular-dependency hazards its own README warns about. Rejected. |
| `$fetch = "a,b"` naming relations in a string at compile time | The explicit part is fine, but validate against the type. Our `load_many` does. |
| Metaprogram generating `TABLE_SCHEMAS` from `TYPECHECKED` messages | Works [V e25, with a difference below], but it makes everyone write a metaprogram. An explicit `Type.[...]` array covers the need. Keep as L2. |
| `#placeholder` for generated code | Works [V e25]. |
| `$where: string` baked, SQL built by `#run`, `#insert` of a bind per member | Compile-time SQL and static binds are right. String filters are not checked; `Code` filters are better. |
| `#modify { return is_a_model(T); }` | Good. Ours also returns a message [V n6]. |
| Migration comparison through `#run` writing `migrations/` | Unfinished: it parses its own `CREATE` strings by line and just logs differences. Keep only the idea of comparing generated DDL. |
| `@on_delete=X` note syntax | Use `@on_delete(cascade)`. |

**What it does poorly:**

- `assert_ok` everywhere instead of error values.
- `@do_not_serialize` is a mouthful.
- All columns are `NOT NULL` with no way to opt out, as its TODO admits.
- Statements are prepared and finalized per call, with no cache.
- `bind(string)` passes a null destructor (`SQLITE_STATIC`) with a `temp_c_string`, so a statement that outlives temp memory is a bug waiting to happen. It also stops at the first NUL (`c_style_strlen`).
- Its enum bind reads every width through `*s32`.
- `Model_Cache` has typos in generated code paths (`statment`) that were never run.
- `#modify` assigning `ignore_returned_rows` is hard to follow.

**A difference to know [V e25]:** rezich reads `code_struct.defined_type.notes`. In Jacket that is empty inside the message loop. Notes are on `Code_Struct.notes[i].text`.

---

## 4. Jai features: what works in Jacket

Both toolchains unless stated. "Use" means it appears in a feature below.

| Feature | Result | Use | Evidence |
|---|---|---|---|
| `@notes` on members and structs via `type_info` | Works at run time and in `#run`, with identical output. Arguments survive as one string: `"references(Org.id)"`, `"default('anon')"`. Spaces warn (`note-with-spaces`, [R]), so use `@index(a,b)` | M1 | V e01 |
| Enum notes | Not in `Type_Info_Enum`, so don't rely on them | - | R |
| `#run` producing constant SQL strings | Works: `SQL :: #run create_table_sql(T)` | M2 | V e10 |
| `#insert #run` of generated code; `#insert -> string {}` | Works in procs, macros and polymorphic bodies | M3, M4 | V e10 |
| `#insert` inside a struct | Works: `Partial(User, "id, email")` is a real struct, and notes carry over | S6 | V e36 |
| `#run` calling the static archive | **Fails:** ``error[runtime-trap]: error during compile-time execution: `sqlite3_libversion` cannot be called while compiling: library `lib/linux-x64/libsqlite3` has no dynamic library (`,no_dll`)`` | - | V e02 |
| `-interp` with the static archive | **Fails** the same way at the first SQLite call: `` `sqlite3_open_v2` cannot be called while compiling``. Rerun `e03` by hand with `jaic ... -interp` | - | V e03 |
| `#run` with `#library` on a shared build | Works, **but it adds a `NEEDED` entry with an absolute path to the final binary**, even when only `#run` calls it. Never ship this | reject | V e04 |
| `#run` with `dlopen` and `dlsym` | **Works, and leaves no dependency** | S3 | V e06, e38 |
| `dlopen` when cross-compiling | **Fails** with `-target aarch64-unknown-linux-gnu`: ``error[unavailable]: ... compile-time code built for Linux calls `dlopen` of `dl`, which the C library of this Linux host does not provide the same way``. Guard it with `IS_CROSS_COMPILING` [V e41] | S3 | V (release only) |
| `#import "POSIX"` for Windows targets | **Fails:** `#assert failed: POSIX requires its documented native platform`. Guard the import with `#if` [V e41: `-os windows`, `-target aarch64-apple-darwin` both `-check` clean] | S3 | V (release only) |
| `run_command` in `#run` | **Unreliable.** The child printed ``error in a process forked by compile-time code: waiting for the body of `close_inherited_process_descriptors` `` and output came back empty, so the check silently passed. Don't use it | reject | V e07 |
| `jailint` with compile-time checks | `n38_1` (bad SQL) reports 0 errors: the check is skipped and does not fail lint. Docs say the sandbox refuses foreign calls [R]. **`jailsp` not tested** | S3 | V (release only) |
| `#modify` on `$T` | Works, and returned text shows up: `#modify rejected the arguments to 'insert': insert needs a model struct` | M3 | V n6 |
| Polymorphic procs and structs (`$T`, `Id(T)`, `Nullable(T)`) | Work. Self and mutual references through `Id(T)` compile | M1, S2 | V e10, e27 |
| Reading a poly struct's parameter | `s.specified_parameters[0].offset_into_constant_storage` into `s.constant_storage` gives the `Type` | M1 | V e10 |
| `for_expansion` over typed rows | Works: `for u: each(db, User, #code it.age > 1)`, including `it_index`, `break`, and an error out-parameter | M3 | V e10 |
| `for_expansion` across a namespaced import | **Fails:** ``error[namespaced-for-expansion]: `for_expansion` is not in scope here``. Import plainly or `using Orm;`. Same rule as `rows()` | layout | V e32b |
| `for_expansion` transaction block | Works: commits at end of body, rolls back on `break` and on `return` | M8 | V e33 |
| `#expand` macros returning two values | Works. The `orm.md` warning that `return f()` of a two-value call crashes did **not** reproduce here [V n33]. Still bind locals first; it costs nothing | - | V n33 |
| `#caller_location` | Works in a proc: file and line for a query log. Not readable as a compile-time value in a macro's `#run` (``error[local-not-accessible]``). Use `$call := #caller_code` | L6 | V e33, first e05 attempt |
| `$call := #caller_code` + `make_location(compiler_get_nodes(call))` | **Works.** Compile errors land on the user's call | M5, S3 | V e05b, n38 |
| `#insert,scope(call) "expr"` | Works: parameter text evaluated in the caller's scope | M5 | V e10 |
| `Code` walking: `$where: Code` + `compiler_get_nodes` | Works. The root is `DIRECTIVE_CODE`, so unwrap `.expression` first. Node kinds: `.BINARY_OPERATOR` (`.operator_type`: `#char "."`, `.IS_EQUAL`, `.LOGICAL_AND`, ...), `.UNARY_OPERATOR`, `.IDENT`, `.LITERAL`, `.PROCEDURE_CALL`, `.BLOCK` | M5 | V e10, e44 |
| `null` in a `Code` tree | It is a `.LITERAL` with `value_type == .POINTER`, **not** an `IDENT`. Treating it as an ident bound `= NULL`, which matches no rows; a bug I hit | M5 | V e10 |
| Enum literal in a `Code` tree | `.OFF` is a `.` binary with a null `left` | M5 | V e10 |
| `#insert where` on a `$where: Code` param | Gives a value of type `Code`: ``type mismatch: expected `bool`, found `Code` ``. Print the unwrapped tree to text instead | M5 | V (an earlier e11, since replaced) |
| `Program_Print.print_expression` | Works on both toolchains | M5 | V e10 |
| Filter without `it.` (`#code age > 30`) | Parses, but a bare name can't be told from a local; a local `age` turned the filter into one bool parameter. Require `it.` and report otherwise | M5 | V n5 |
| `if false { ... }` | **Its body is not type-checked at all.** Compile-time shadow checks need `skip := false; if skip {...}` | M5 | V n16 |
| Backtick that declares a caller name twice | ``error[proc-already-declared-scope]: `it` is already declared in this scope`` on a second call in the same scope. Declare `it` locally in the macro instead | M5 | V n11 (earlier) |
| `using` flattening | `using stamps: Timestamps` flattens; `.USING` flag present, access through `value.stamps.created` | M10 | V e10 |
| `using #as` | `Database { using #as db: Db; ... }` passes to `exec`, `query_value` and the like | S1 | V e20 |
| `Any` | Works through `..Any`. A bare float literal is float32 (existing README caveat). `f := 0.1` is float32 and misses a REAL `0.1`. A float64 or a filter literal matches | S5 | V e10 |
| Enums and `enum_flags` as columns | Work, including `it.state == .BANNED` and `(it.flags & .C) != 0` in filters. A value outside the enum reads back unchecked | M10 | V e10, e29 |
| `#type,distinct` and `Apollo_Time` | `bind` **fails at run time:** `MISMATCH (cannot bind parameter 1 of type VARIANT)`. `Type_Info_Variant.variant_of` gives the base, so generated code casts | M10 | V e29 |
| Operator overloads on `Col(O, V)` | Work and catch bad types and wrong tables at compile time. `#symmetric` works. **`&&` is not overloadable** (``a value of type Expr(User) cannot be used as a condition``). `&` is, but binds tighter than comparison, so parentheses are needed | S5 | V e26, n26 |
| `#bake_arguments` | Works, on values and `$T` | L1 | V e22 |
| `#add_context` | Works in the program and in a module. All field names share one `#Context`, so pick a unique name | L1 | V e21, e32 |
| User procedure with `string` before `..Any` | The checkout warns on a literal with no `%`: `warning[format-extra-argument]`. Seen for a wrapper in a program file, not for the binding's `exec` from a module | L1 | V e21 |
| `#placeholder` + message loop | Works: generates `ALL_MODELS :: Type.[...]`. Binary ran and listed the models | L2 | V e25 |
| Run-time type table | `get_runtime_info().type_table` lists structs with notes; needs `#import "Compiler"` | L2 | V e24 |
| `@Interpolates("sql")` | Works: `"... age > %min and name like %who"` with `%(expr)`. Holes are real code, so unknown names are errors in the string. It rewrites holes to `%`, so **SQL modulo must be written `%%`**, since `%` is then ambiguous. Jacket extension [R] | S8 | V e23, n23 |
| `return,invoker`, `#scope_caller`, `caller.x` | **Only on the checkout. Release v0.44.0 fails:** `expected expression, found ','` and ``directive `#scope_caller` is not supported in this position`` | avoid | V n47, e47 |
| Backticks in macros | Compile on both. The checkout warns `deprecated-backtick` **only in the program's own files**; in a module there is no warning [V e48, and R]. Keep backticks, only inside the module | M3 | V e10, e48 |
| `,, allocator = pool` through procs and macros | Works, including `,, temp` | M6 | V e30 |
| Stdlib differences | `talloc_string` exists on release but a program declaration with the same parameters compiled only on the checkout; `Basic` differs. Test on both | all | V e30 |
| Codec on a type: `T.sql_encode`, found by `#exists(V.sql_encode)` | Works from generated module code | S7 | V e50 |
| Module layout `sqlite/orm/module.jai`, `#import "sqlite/orm"(TRACE = true)` | Works. It sees the same `Db` as the plain `#import "sqlite"`, and module parameters work. Verified with a stand-in module, not the real one | layout | V e32 |
| `#run` reading files into constant arrays | Works: `MIGRATIONS :: #run load_migrations("migrations")` | M9 | V e28 |

---

## 5. Design principles

1. **No hidden queries.** Every statement comes from a call the user can see. Accessing a member never runs SQL, and `Id(T)` holds only a number. A test helper counts statements with `sqlite3_trace_v2` [V e27].
2. **Always an escape hatch.** `query_all(db, Row, "any SQL")` stays. `row_as` and `bind_struct` work on models. Every ORM type is a plain struct, and `to_sql(...)` shows the generated text. `orm_sql(T)` constants are public.
3. **Errors as values.** Everything returns `Sqlite_Error` last, like the binding. No asserts in the library's own paths. Mistakes in code are compile errors where possible.
4. **Coexist.** No existing name changes meaning. `sqlite/module.jai` changes only additively (see "Optional additive fixes"). Programs that don't import `sqlite/orm` compile exactly as before.
5. **Constant SQL.** SQL text is known when compiling, except for the explicit dynamic builder (S5). Parameters are always bound, never spliced. Only source-code literals are inlined.
6. **The struct is the schema.** No separate schema file or generated files. Notes state only what the type cannot.
7. **Destructive changes need a signature.** No migration drops data without an explicit call that names the risk.
8. **Costs are visible.** Allocation follows `context.allocator`. Borrowed strings are named as such. No hidden thread or global state, except the per-connection cache you asked for.
9. **Reports land on the user's line.** Use `$call := #caller_code`.

---

## 6. Prioritized features

The `Status` line in each entry says how much is proven. In the API blocks, imports are as for a user program:

```jai
#import "Basic";
#import "sqlite";
#import "sqlite/orm";    // Plain import: `for` over results needs it. `Orm :: #import` then `using Orm;` works too.
```

### MUST

#### M1. Model definition through struct notes

Any struct can be a model; there is no base type. Notes:

| Note | Where | Meaning |
|---|---|---|
| `@table(name)` | struct | Table name. Default: struct name verbatim. No pluralizing. |
| `@primary_key` | member | One-column key. Integer keys are rowid aliases. |
| `@primary_key(a,b)` | struct | Composite key, by member name. No spaces. |
| `@unique`, `@unique(name)` | member | Same `name` on several members makes a composite constraint. |
| `@unique(a,b)` | struct | Named composite form. |
| `@index`, `@index(name)` | member | Same name means composite, in declaration order. |
| `@default(sql)` | member | SQL literal default. Must agree with the Jai initializer (checked). |
| `@db_default(expr)` | member | SQL expression, wrapped in parentheses. Omitted from `INSERT`; returned by `RETURNING`. |
| `@references(Type.member)` | member | FK for a plain integer member. Prefer `Id(T)`. |
| `@on_delete(action)`, `@on_update(action)` | member | `cascade`, `restrict`, `set_null`, `set_default`, `no_action`. |
| `@ignore` | member | Not stored. |
| `@column(name)` | member | Column name differs from member name. |
| `@renamed_from(old)` | member | Used by the planner (S4). |
| `@as_text` | enum member | Store the enum name instead of the number. |
| `@json` | member | Store as JSON TEXT (S7). |
| `@u64_bits` | `u64` member | Accept storing the bit pattern (M10). |
| `@flatten` | struct member | Nested struct's members become `member_field` columns. |
| `@without_rowid`, `@not_strict` | struct | Table options. |

```jai
Status :: enum u8 { ACTIVE; BANNED = 5; }

Timestamps :: struct { created: s64; @db_default(unixepoch()) }

Org :: struct @table(orgs) {
    id:   s64;    @primary_key
    name: string; @unique
}

User :: struct @table(users) {
    using stamps: Timestamps;
    id:     s64;              @primary_key
    email:  string;           @unique @column(email_address)
    age:    int = 18;         @index @default(18)
    nick:   Nullable(string);
    state:  Status;
    org:    Id(Org);          @on_delete(cascade)
    boss:   Nullable(Id(User));
    avatar: [] u8;
    cache:  string;           @ignore
}

#run check_model(User);      // Optional: reports at this line. Every ORM call checks anyway.
SCHEMA :: Type.[Org, User];
```

Validation, by a compile-time `model_problem(T)`:

- Unknown note names, so `@primay_key` fails: `User.id: unknown note @primay_key` [V n45].
- Not exactly one primary key.
- A type with no SQL form without `@ignore` or `@json`.
- `@default` disagreeing with the initializer [V e49].
- Duplicate column names.
- `@references` naming a missing type or member. Look it up through `get_type_table()` at compile time, or insist on `Id(T)` [P].

**Status:** note parsing, `Id`, `Nullable`, `using`, `@column`, `@ignore` and unknown-note errors [V e01, e10, n45]; `@db_default`, `@references` checks, `@flatten`, composite forms [P].

**Jai features:** `@notes`, `type_info`, `#run`, `compiler_report`, `using`, polymorphic structs, `specified_parameters`.
**Draws on:** Drizzle and sqlite_orm's reflected form (struct as truth); rezich (notes on members); TypeORM decorators (reject the runtime part).

**Tests:**

- `model_columns(User)` returns the exact names, order and types above.
- `@column(email_address)` yields a column named `email_address`.
- `@ignore` members are absent.
- `using` members flatten; a member named like a flattened one is a compile error.
- Compile-fail cases: `@primay_key`, no key, two keys, `[] int` member with no `@json`, `@default(18)` with initializer 21 reporting `initializer is 21 but @default says 18` [V e49].
- A note containing a space warns (check the exact text).
- `Self :: struct { id: s64; @primary_key parent: Nullable(Id(Self)); }` and mutual `Id` references compile [V e27].

#### M2. Table creation from a model

```jai
err := create_table(db, User);              // CREATE TABLE IF NOT EXISTS plus indexes.
err = create_tables(db, SCHEMA);            // In dependency order, in one transaction.
SQL :: #run create_table_sql(User);         // The text, for logs, tests and migration files.
```

Generated for the model above, in shape [V e10, modulo `@db_default`]:

```sql
CREATE TABLE IF NOT EXISTS "users" ("created" INTEGER NOT NULL DEFAULT (unixepoch()), "id" INTEGER PRIMARY KEY,
 "email_address" TEXT NOT NULL UNIQUE, "age" INTEGER NOT NULL DEFAULT 18, "nick" TEXT, "state" INTEGER NOT NULL,
 "org" INTEGER NOT NULL REFERENCES "orgs"("id") ON DELETE CASCADE, "boss" INTEGER REFERENCES "users"("id"),
 "avatar" BLOB NOT NULL) STRICT
CREATE INDEX IF NOT EXISTS "users_age_idx" ON "users" ("age");
```

Rules:

- **`STRICT` by default**, since `cannot store BLOB value in TEXT column` catches real bugs [V e46]. Opt out with `@not_strict`.
- **`NOT NULL` unless `Nullable(T)`.** Primary keys don't count as nullable; `SQLModel`'s `id: int | None` confusion doesn't arise since an integer key of 0 means "assign one".
- **Quote every identifier**, doubling `"`. The build has `SQLITE_DQS=0`, so `"x"` is always an identifier [R README].
- **Order by dependency.** `create_tables` sorts by FK, and cycles need `pragma defer_foreign_keys` or an order the user gives. SQLite permits forward references at create time [P, test it].
- `open` does not turn on foreign keys. **Decide:** `create_tables` doesn't change pragmas; provide `open_orm(path)` or `configure(db)` setting `foreign_keys = ON`, `journal_mode = WAL` and a busy timeout, explicitly opt-in.

**Status:** DDL and indexes [V e10]; `create_tables` ordering [P].

**Jai features:** `#run` constants, `type_info`.
**Draws on:** rezich's generated `TABLE_SCHEMAS`; sqlite_orm `sync_schema`, minus the destructive part.

**Tests:**

- Exact DDL strings for a small model.
- Round-trip: `sqlite_schema.sql` contains it; `pragma_table_info` gives the expected `notnull`, `pk`, `dflt_value`.
- `create_table` twice is a no-op.
- Reserved words (`order`, `group`) and a name with a quote work.
- Insert a `BLOB` into TEXT and get the message `cannot store BLOB value in TEXT column b.x` [V e46]; assert the code too (not yet observed).
- With `foreign_keys = on`, `ON DELETE CASCADE` deletes children.

#### M3. Typed CRUD

```jai
stored, err := insert(db, User.{email = "ada@x", age = 36, org = .{acme.id}});  // The stored row, via RETURNING.
user, found, err2 := find(db, User, 42);        // No row: found = false, err OK. Not an error.
org, ok, err3 := find(db, user.org);            // Id(Org) knows its table.
err = update(db, user);                         // By primary key, all non-key columns.
err = delete(db, user);                         // By primary key.

rows, err4 := select(db, User, #code it.age > min, order_by = #code it.age, desc = true, limit = 10);

for u: each(db, User, #code it.state == .ACTIVE, error = *e) print("%\n", u.email);   // One at a time. Borrowed strings.

n, err5 := update_where(db, User, #code it.age = it.age + bump, #code it.id == id);
n, err6 = delete_where(db, User, #code it.age < 18);
stored, err7 = upsert(db, user, #code it.email);   // ON CONFLICT(email) DO UPDATE ... RETURNING.
```

Behavior:

- **Key handling:** an integer key of 0 binds NULL so SQLite assigns it; any other value is explicit. One SQL text covers both [V e49].
- **Defaults:** `insert` always writes the struct's value, and the Jai initializer supplies the app-side default. So `age: int = 18` works with no tri-state or "skip". `@db_default` columns are omitted and read back [V e49].
- **`where` is required on `update_where` and `delete_where`.** No default parameter, so forgetting it is a compile error: `missing argument for baked parameter 'where'` [V n44_1]. `#code true` is rejected with a pointer to an explicit `all_rows = true` [V n44_2 for the rejection; the flag itself P].
- `set` takes one assignment or a block `#code { it.age = 1; it.name = "z"; }` [V e44].
- `find` not found is not an error: three returns, so the caller can't confuse them. `query_row` keeps returning `.DONE`.
- `update` with no such row: `changes(db) == 0`, not an error. Return `n, err`? **Proposed:** `update` returns `Sqlite_Error`, and `update_where` returns the count.
- `delete(db, value)` takes the value; `delete_by_id(db, User, id)` also exists; a `Partial` works if it has the key.
- `insert_many(db, values)` wraps a transaction with one prepared statement (S1 reuses it). `RETURNING` optional via `insert_many_ids`.
- Keep macros thin: **compute SQL and bind parameters in the macro, and read rows in one per-model procedure** (`collect_rows`). That halved compile time in the 200-model program (5.7 s to 2.7 s) and shrank it by 1.5 MB [V scale].

**Status:** `insert`, `find` (both forms), `update`, `select`, `each`, `update_where` [V e10, e44]; `upsert` as raw SQL [V e49]; `delete`, `delete_where`, `insert_many`, `delete_by_id` [P, same mechanism].

**Jai features:** `$T`, `#modify`, `#expand`, `#insert #run`, `for_expansion`, `Code`, multiple returns.
**Draws on:** rezich (`insert` returning the stored row, compile-time SQL); Jacket Postgres ORM (macro-based statement building); Prisma (required `where`, `undefined` lesson).

**Tests:**

- `insert` returns assigned ids 1, 2; explicit 50 stays 50 [V e49].
- Default expression returned: `created > 1000000000`.
- `find` for missing id: `found == false`, `err.code == .OK` [V e10].
- `update` changes one row; `select` reads it back. Update then query raw SQL to confirm.
- `update_where` with `age +bump` over a known set: sum 10+25+35 = 70 [V e44].
- Unique violation: `err.code == .CONSTRAINT`, `err.extended == C.CONSTRAINT_UNIQUE`.
- Upsert: id kept, age updated, `n = n + 1` gives 2 [V e49].
- `each` with `break` then rerun starts over; an error in the loop lands in `error`.
- `each` with a closed `Db` body never runs and `error.code == .MISUSE`.
- Compile-fail: `insert(db, 42)` [V n6].

#### M4. Row mapping: generated, positional, strict about NULL

Generate per model one `read_row(s, *out)` with `column(s, i, type_of(out.x))` per column and one binder. Don't walk `Type_Info` per row. A generated reader is **3.7x faster** than `row_as` (177 ms against 651 ms for 500,000 rows of 8 columns) [V e40]. Hand-reading two of those columns costs 75 ms, so the floor is near.

Strictness:

- `read_row` trusts position when the ORM wrote the SELECT.
- A NULL in a non-`Nullable` member, reachable through views, joins or `@not_strict` tables, is an **error**, not zero. Today's `row_as` gives `0` and `''` silently [V e29], and that stays for existing callers. The cost is `column_type` per non-nullable column; measure it, and if it matters make it a debug-build check [P].
- For raw queries into a struct (`fetch`, M7), resolve names to indices once after prepare, not per row.

**Jai features:** `#insert #run`, `type_of`, overload resolution on `column`/`bind`.
**Draws on:** ODB's generated accessors; sqlx (`UnexpectedNull`).

**Tests:**

- Every supported type round-trips: all integer widths, including `s64` min/max.
- Column order differs from member order in raw queries.
- NULL into non-nullable: `err.code == .MISMATCH`, message naming column and member.
- `row_as` behavior unchanged.

#### M5. Type-safe filters: `Code` to SQL

The main query interface, for `select`, `each`, `update_where`, `delete_where`, `count`, `exists`.

```jai
min := 30; pattern := "%@x";
a := select(db, User, #code it.age > min && like(it.email, pattern));
b := select(db, User, #code it.state == .BANNED && it.nick == null);
c := select(db, User, #code (it.flags & .C) != 0 && it.age >= min - 6 + 1);
d, err := count(db, User, #code lower(it.email) == "ada@x");
```

**The walk.** `$where: Code`, then `compiler_get_nodes`, unwrapping `DIRECTIVE_CODE`:

1. A subtree that does not mention `it`:
   - A literal: inline numbers and strings (doubling `'`). `null` becomes `NULL`.
   - Otherwise it's a **parameter**: print with `Program_Print.print_expression`, emit `?`, and generate `P0 := (#insert,scope(call) "expr");` then `bind(s, 1, P0)`. It evaluates once, in the caller's scope, with static overloads, so `Any`'s float32 issue goes away for float64.
2. `it.member` is a column. Report unknown members from the walker, so the error is on the user's line [V n1, first version].
3. `&&`, `||`, `!`, `==`, `!=`, `<`, `<=`, `>`, `>=`, `+`, `-`, `*`, `/`, `&`, `|` map to SQL. Add `%` too; the prototype has not tried it. `== null` and `!= null` become `IS NULL` and `IS NOT NULL`.
4. `it.col == .NAME` looks up the enum's value through the column's `Type_Info_Enum`; `@as_text` columns emit the name [P for text].
5. Calls to stubs the module declares: `like`, `glob`, `in`, `lower`, `upper`, `length`, `between`, `coalesce`, `sql("raw %(it.col) fragment %param")`. Anything else is a compile error at that node: `foo has no SQL form here` [V n4].
6. No mention of `it` at all, other than the literal `true`: compile error [V n5].

**The shadow check.** The same walk writes a Jai copy of the expression over `it` and `P0..`, inserted as:

```jai
SKIP := false; if SKIP { it: T; shadow_ok: bool = (it.age > P0) && like(it.email, P1); }
```

So the compiler checks `it.agee`, `it.age > "x"`, `it.age + 1` (``expected `bool`, found `s64` ``) and `it.email > min` (`` `string` and `s64` cannot be combined``) for free, with its own suggestions: ``type `User` has no member `agee` ... help: a member with a similar name exists: `age` `` [V n1, n2, n8, n9]. `it.state == .MISSING` is caught earlier by the walker, on the user's line: `Status has no value MISSING` [V n7].

Details that matter:

- `SKIP` must be a variable. **`if false` is not checked** [V n16].
- The stubs and the `operator ==` overloads for `Nullable` (with `*void` and `T`) must be in the module, since the shadow resolves there.
- **Weakness:** shadow errors point into `<#insert at .../module.jai>` with the generated line, not the caller's. The message and the printed expression make it findable, but the walker should pre-empt what it can (unknown columns, unsupported calls) so those land on the user's line. Look for a way to attach the caller's location; I did not find one.
- **Float32 parameters.** `f := 0.1` is float32, so comparing to REAL `0.1` matches nothing [V e10: 0 rows, literal and float64 both 1]. Emit `#assert type_of(P0) != float32` when the column is float64, with a message suggesting `cast(float64)` [P].
- **Equality with `Id(T)`:** compare `it.org == user.org`; or `it.org.value`. Decide one and add operators accordingly [P].
- **Comparing `Nullable` with `==` in SQL:** `it.nick == x` with x NULL at run time is `= NULL`, which matches nothing. Provide `is_distinct_from` or document it (sqlpp23 lesson) [P].
- **Empty `in()` list:** `IN (SELECT value FROM json_each('[]'))` is false and correct. Add it as a test.

**`order_by`** takes `#code it.age`, or `#code .[it.age, it.id]` [P for the list], with `desc`. **`limit` and `offset`** are baked if constant, else parameters [P]. **`from_sql`**, as the Postgres ORM offers: filter over a user subquery [P].

**Status:** walker, shadow, parameters, enums, flags, `like`, `lower`, null, errors [V e10, n1-n5]. Aggregates, `in`, `sql(...)`, list `order_by` [P].

**Jai features:** `Code`, `compiler_get_nodes`, `#insert,scope()`, `#caller_code`, `Program_Print`, `compiler_report`.
**Draws on:** Jacket Postgres ORM (the `#code it.x` shape; write your own); sqlite_orm's `where(c(&User::id) > 3)`, without templates; Drizzle's column types.

**Tests,** with SQL text asserted through an exposed `filter_sql(T, code)` constant:

- `it.age > 3` is `("age" > 3)`; a local gets `?` and a bound value.
- `it.nick == null` is `("nick" IS NULL)` and finds the NULL row, and does **not** produce `= NULL` [V e10].
- `@column` names used, not member names.
- A parameter with a side effect (`next()`) evaluates exactly once.
- A string literal with `'` is escaped: `it.name == "o'neil"` finds the row.
- Injection: a parameter holding `'; drop table users; --` finds nothing and the table survives.
- `float64` `0.1` finds a row, and float32 is a compile error.
- Boundaries: empty table; 0 rows.
- Compile-fail set, each with expected text: `it.agee`, `it.age > "x"`, `.MISSING`, `foo(it.age)`, `#code age > 30`, non-bool filter.
- `for` loops in a caller where a local is itself named `it`: the parameter text `it.x` of the outer loop would be taken as a column. **Document:** `it` in a filter always means the row; assign outer values to a local first. Add as a test.

#### M6. Allocator and ownership rules

Today: `column` and `row_as` borrow; `query_*` copy to temp [R]. Observed:

- Borrowed strings silently change after the next `step`: `first` read `one`, then `two` [V e30].
- Temp strings are dead after a reset, yet in the test the bytes happened to survive (`name='one'`) [V e30]. So this bug hides rather than crashes. Don't assert on the corrupted value in tests; use a memory debugger or a poisoning allocator.

**Rules** to state at the top of the README section and hold everywhere:

| API | Rows | Strings, blobs | Lifetime |
|---|---|---|---|
| `each`, `for row: rows(*s)` | one on the stack | **borrowed** from SQLite | until the next iteration |
| `select`, `find`, `insert`, `fetch`, `load_many` | `context.allocator` | `context.allocator` | until the caller frees |
| `query_all`, `query_row`, `query_value` (existing) | temp | temp | unchanged |

Differences from `query_*` are deliberate: ORM calls use the `,, allocator` convention, which works through procs and macros [V e30]:

```jai
rows, err := select(db, User, #code it.age > 3);                // Heap. Caller frees: free_rows(rows).
rows, err = select(db, User, #code it.age > 3,, temp);           // Same shape as query_all.

pool: Flat_Pool; defer fini(*pool);
page := Allocator.{flat_pool_allocator_proc, *pool};
rows, err = select(db, User, #code it.age > 3,, allocator = page);  // Free everything with reset(*pool).

keep := copy_row(row);                                          // Deep copy out of a loop, into context.allocator.
```

**Decide:** the prototype's `select` used temp to match `query_*`. I recommend `context.allocator` for ORM calls, as above; with `,, temp` it costs one extra token, and long-lived results become hard to get wrong. This is a user decision, listed in section 10.

Also:

- `free_row(*row)` and `free_rows(rows)` are generated per model: they free members that own memory, skipping members the ORM didn't allocate. Rows from `select` own each string separately. For bulk use, recommend a pool.
- `Sqlite_Error.message` stays in temp, like the binding.
- `load_many` groups are slices of one array; freeing goes through `free_loaded`.
- Don't let `each` hand out `*it` with hidden ownership. A body that stores `it.name` is the classic trap; `each`'s doc comment shows `copy_row`.
- Debug aid: a module parameter `DEBUG_BORROWS` could overwrite a row's borrowed bytes between iterations to catch retained pointers. [P, later]

**Jai features:** `,,`, `context.allocator`, generated deep copy, `Flat_Pool`.
**Draws on:** Jai idiom; rezich's `allocator=temp` parameters (rejected form).

**Tests:**

- `select` results survive `reset_temporary_storage()` [V e30 mechanism].
- `,, temp` results allocate only in temp: a counting allocator as `context.allocator` sees 0 calls.
- Pool: `pool.current_point` grows; results read after temp reset; `reset(*pool)` clean.
- Default heap with `Memory_Debugger`/`Extensions` leak check: `free_rows` leaves no leak [P mechanism: check `docs/stdlib/memory-debugger.md`].
- Empty strings and blobs round-trip without allocating.
- `copy_row` from an `each` body remains valid after the loop.

#### M7. Raw SQL that keeps the model's mapping

```jai
rows, err := fetch(db, User, "select * from users join orgs on ... where orgs.name = ?", name);
n, err2 := fetch_value(db, int, "select count(*) from users");
Row :: struct { author: string; posts: int; }
stats := fetch(db, Row, "select u.email as author, count(*) as posts from posts p join users u on u.id = p.author group by 1");
```

`fetch` is `query_all` with M6 ownership, M4's strict NULL, name resolution once per statement, and honoring `@column`. The existing `query_all` and `row_as` remain. Unknown result columns are an error here (rezich's check, by default), not silently ignored; `allow_extra = true` opts out [P]. Pair with `S3` to check at compile time.

**Status:** `query_all` works; the `@column`-aware mapping [P].

**Tests:**

- Join result into an ad hoc struct.
- `@column` mapping honored.
- Missing column errors, naming it.
- `select *` against a model with `@ignore`.

#### M8. Transactions as a block

```jai
for tx: transaction(db, *err) {
    a := insert(db, order);
    insert(db, line);
    if a.total < 0 break;     // Rolls back.
    if bad return;            // Rolls back too.
}
// Commits when the body reaches its end; a commit failure lands in err.
if err.code ...

```

Existing `begin`, `commit` and `rollback` stay. `transaction` nests: when already inside one, it uses a generated savepoint.

**Status:** `for tx: transaction` with commit, `break` and `return` [V e33]. Nesting, `.IMMEDIATE` mode parameter [P]. `continue` also rolls back under this mechanism (inner loop never finishes); document it or reject it, and add a test [P].

**Jai features:** `for_expansion`, `defer`, inner-loop `break`.
**Draws on:** existing `begin`/`rollback`; Drizzle's `db.transaction()`, without closures.

**Tests:**

- Commit: row visible after.
- `break`: count unchanged; `in_transaction` false [V e33].
- `return` from inside: rolled back and connection not left in a transaction [V e33].
- Nested with inner `break`: inner rolled back, outer commits.
- BUSY on commit surfaces in `err` and rollback runs; use two connections on a temp file.
- SQLite auto-rollback (`.FULL`-like) case: covered by existing `rollback` logic.

#### M9. Explicit migrations

```jai
MIGRATIONS :: #run load_migrations("db/migrations");     // Relative to this file. Embedded, nothing on disk at run time.

applied, err := migrate(db, MIGRATIONS);
status := migration_status(db, MIGRATIONS);              // PENDING, APPLIED, MODIFIED, MISSING, OUT_OF_ORDER.
```

- Files are `NNNN_name.sql`. A bad name or repeated number is a compile error at the `#run` [V e28 for loading; errors P]. Forward-only: no `down` files. Diesel's `redo` is handy but down-migrations rot; **decision noted in section 10**.
- Ledger table `orm_migrations(version, name, digest, applied_at)`; refuse on an edited file [V e28], `allow_modified` to override.
- Each migration runs in one `BEGIN IMMEDIATE` and rolls back whole on failure: `create table a; create table a` leaves no `a` [V e28]. SQLite DDL is transactional [V e46].
- Digest: the experiment uses 64-bit FNV-1a, only to prove the flow. It detects accidental edits, which is the goal. Prefer SHA-256 if `internal/crypto/sha` [R, used by Jacket's Postgres module] is fine to import. The repo's `blake3` binding must not become a dependency.
- `-- orm: no-transaction` first line for the rebuild case, where FK pragma must go outside the transaction.
- Optional `PRAGMA user_version` set to the highest number, for external tools.
- **Compile-time replay.** With S3 on, apply `MIGRATIONS` to the compile-time SQLite and compare it to DDL from `SCHEMA` so that a model and its migrations can't drift unnoticed. A cheap shadow database [P, S3 mechanism verified].
- `migration_sql_for(T)` helper to start a file from `create_table_sql`.

**Status:** embed, ledger, edited-file refusal, rollback on failure [V e28].

**Jai features:** `#run` file reads, constant arrays.
**Draws on:** Jacket's Postgres migrations (statuses, embedding); Diesel `embed_migrations!`; Prisma checksums.

**Tests:**

- Applies two, then 0 on the second run [V e28].
- Edited digest: `ERROR` and `migration 0002_age.sql was edited after it ran` [V e28].
- Failing script leaves nothing behind [V e28].
- Skipped/out-of-order numbers reported.
- File DB: migrate, close, reopen, 0 applied.
- Concurrent migrators: second waits on `IMMEDIATE`, then sees applied [P].

#### M10. Values: NULL, enums, blobs, dates, nested structs

Generated bind and read per member kind:

| Jai member | Column | Notes |
|---|---|---|
| integers (`s8..s64`, `u8..u32`), `bool` | INTEGER | range-check on read optional |
| `u64` | INTEGER, **as its bit pattern** | Round-trips, but `? > 0` is false for 2^64-1 and it reads as -1 from SQL [V e29]. **Compile error by default; `@u64_bits` to accept.** |
| `float64`, `float32` | REAL | float32 round-trips [V e29]. **NaN stores as NULL, so it fails `NOT NULL`** [V e29]. Inf works. Document. |
| `string` | TEXT | Embedded NUL round-trips [V e29]. |
| `[] u8` | BLOB | Empty blob stays `blob`, not NULL [V e29]. |
| `[N] u8` | BLOB | Binding works; `row_as` **leaves it zeroed silently** [V e29]. Generated reader checks length and copies. Mismatch is an error. |
| `enum`, `enum_flags` | INTEGER | Reads without a check; 9 prints `(enum out of range: 9)` [V e29]. Generated reader may validate plain enums; flags can't be. |
| `enum` with `@as_text` | TEXT | Via `Type_Info_Enum.names`; unknown text is an error value [V e29]. Renaming a value is a data migration. |
| `Nullable(T)` | nullable | `has_value = false` is NULL, and **the zero value is NULL**, unlike Postgres's type [R]. Build with `some(x)`, read `.value`, `or_else(x, d)`. |
| `Id(T)` | INTEGER FK | `Nullable(Id(T))` [V e10]. |
| `#type,distinct` | base type | Generated code casts; `bind` alone fails with `MISMATCH` [V e29]. |
| `Apollo_Time` | INTEGER unix ms, or `@as_text` ISO-8601 | S128-based; `bind` alone fails [V e29]. Subtract `APOLLO_TIME_FOR_JAN_1_1970` [R]. |
| `Unix_Seconds :: #type,distinct s64` | INTEGER | Recommended default: `unixepoch()`, `datetime(x,'unixepoch')` work [V e29]. |
| `Calendar_Time` | TEXT ISO | `calendar_to_iso_string` exists [V e29]; parsing it back needs writing or the `Extensions/Time` module (check). |
| nested struct, `using` | flattened | [V e10] |
| nested struct, `@flatten` | `member_field` | [P] |
| nested struct, `@json` | TEXT | S7 |
| type with `sql_encode` | as declared | S7 |
| anything else | - | compile error naming the member |

Types that can never round-trip correctly (`*T`, `Any`, unions, `[..] T` without `@json`) are compile errors.

**Tests:** one round-trip per row of the table, including the known odd results: `u64` max, NaN into NOT NULL `CONSTRAINT`, `[16] u8` wrong length, NUL in text, empty blob `typeof == 'blob'`, `Status` 9, unknown `@as_text` name, `Nullable` empty vs value `""` (NULL vs empty).

---

### SHOULD

#### S1. Prepared statement cache

`Db` is passed by value and is only a handle, so the cache can't live there. Use `#as` [V e20]:

```jai
Database :: struct {
    using #as db: Db;     // Every binding call accepts a Database.
    cache: Statement_Cache;
}

d: Database;
err := open_database(*d, "app.db", cache_capacity = 128);
defer close_database(*d);          // Finalizes cached statements, then closes.

exec(d, "pragma journal_mode = wal");                 // Binding call. Plain Db.
rows := select(*d, User, #code it.age > 3);           // ORM call. Cached.
rows = select(d.db, User, #code it.age > 3);          // Same call, uncached.
clear_statement_cache(*d);
```

- Per-connection; LRU by SQL text; capacity 128 [R sqlite3, sqlx 100]. Use the `persistent` flag on prepare.
- **`C.stmt_busy` before reuse.** The same SQL nested on one statement restarts the outer loop: 11 iterations where 3 were right, stopped only by a guard [V e42]. If busy, prepare a fresh one, not cached.
- Reset and `clear_bindings` on checkout and on return. A statement left mid-step blocks: `drop table` gave `LOCKED / database table is locked` until reset [V e20]. `each`'s `for_expansion` resets on exit, including `break` and `return`.
- Schema change is handled by `prepare_v3`: `select *` after `ALTER` saw the new column [V e20].
- ORM macros compile against one internal procedure with overloads for `Db` (prepare, finalize on `defer`) and `*Database` (cache, reset on `defer`) through `db: $D` [P: `$D` with `*Database` unverified].
- `S5` dynamic SQL and bound `IN` lists stay out of the cache, per Diesel's rule, unless asked.
- Not thread-safe. A `Database` belongs to one thread at a time.
- Gain: 200,000 trivial lookups at 372-513 ms uncached against 97-103 ms cached, so 4-5x [V e20]. Smaller on real queries.

**Jai features:** `using #as`, `Hash_Table`, polymorphism.
**Draws on:** sqlx, Diesel, Python `sqlite3`; SQLAlchemy's compiled cache (string only, so half of this).

**Tests:**

- `prepares == 1` after 1,000 identical calls [V e20].
- Nested identical `each` gives right rows, and 2 live statements.
- LRU eviction finalizes; `close_database` with outstanding entries doesn't leak: `sqlite3_next_stmt` returns null.
- `ALTER` then reuse.
- Failed prepare not cached.
- `DROP TABLE` right after a finished `each` succeeds.

#### S2. Relationships, with an honest answer to N+1

```jai
Post :: struct @table(posts) { id: s64; @primary_key author: Id(User); @index title: string; }

users, err := select(db, User, #code it.age > 30);
posts, err2 := load_many(db, users, Post, "author");      // One statement.
defer free_loaded(*posts);
for u, i: users  for posts.groups[i] print("% wrote %\n", u.email, it.title);

authors, err3 := load_one(db, posts_list, #code it.author);   // Reverse. One statement.
```

**The honest answer:**

- **Nothing loads implicitly.** There's no `user.posts` field and no pointer in `Id(T)`. Reading a member never runs SQL. So an accidental N+1 can't hide; it can only be a loop the user wrote.
- **Writing that loop is allowed and, on SQLite, often fine.** With 5,000 parents and 15,000 children: **5,000 statements in 36 ms against 1 statement in 12 ms** in memory, and 30 ms against 9 ms on a WAL file [V e27, e27b]. About 3x, because queries are function calls, not round-trips. SQLite's docs state this, and say the pages of the SQLite website run about 200 statements each [R].
- **`load_many` is still better:** 3x faster, one statement, aligned groups, and one read snapshot if done in a transaction. It's the recommended path, with no claim that loops are wrong.
- **Don't use Drizzle's JSON aggregation by default.** It's one statement, but pays for JSON encode and decode, and is harder to check. Later, L4.

**Mechanism [V e27]:** bind the parent ids as one JSON array:

```sql
SELECT ... FROM "posts" WHERE "author" IN (SELECT value FROM json_each(?)) ORDER BY "author"
```

The text is constant, so it can be cached. It avoids the 32,766 bound-variable limit [V e27 printed limit] and needs no temp tables. JSON is built in. Sort by FK, walk once, and hand out slices into a single array via a hash of parent id to index. A child with no parent in the list can't occur.

Foreign key by name `"author"` is checked at compile time: `#run` confirms a member exists and is `Id(ParentType)` or `Nullable(Id(ParentType))`. Better later: infer it when unique, so `load_many(db, users, Post)` [P]. Add `order_by` and `where` on the children [P].

Many-to-many: a join model is an ordinary struct, plus two `load_many` calls. Provide `load_through` later (L3). No magic pivot tables.

**Jai features:** `Id(T)`, `$foreign_key: string` baked, `#run` validation, `#insert`.
**Draws on:** Diesel's `belonging_to`/`grouped_by`; SQLAlchemy `selectinload` (up to 500 parents per statement; ours is one); Prisma's `relationLoadStrategy` (rejected: hides statement count).

**Tests:**

- Trace count: `statements == 1` [V e27]; a helper `count_statements(db, code)` for users.
- `groups[i]` contains only children of `users[i]`, for every i [V e27 sample].
- Parent with no children has an empty slice, not null-crash.
- Empty parents: 0 rows [V e27].
- 40,000 parents past the 32,766 limit works.
- Nullable FK: NULL children skipped, `load_one` gives empty `Nullable`.
- Duplicate parents in the input (same id twice): decide and test.
- `"nope"` as FK name is a compile error.
- `Id(Post)` passed to `find(db, User, ...)` is a compile error.
- `load_one` dedupes ids.

#### S3. Compile-time SQL checking against the model

Real SQLite validates all SQL in `#run`. Failures appear on the user's line [V e38]:

```jai
rows := fetch(db, Row_Good, "select email, age as n from users where age > ?", 1);
// n38_1.jai:73:23: error[metaprogram-report]: no such column: emial
// n38_2.jai:74:23: error[metaprogram-report]: result column 'n' has no member in Row_Bad
```

**What it can check:** syntax, tables and columns against `SCHEMA` DDL (no need for hand-written schema files), result columns against the row struct, parameter counts against argument counts when known, and migrations against models.

**Why not at run time on first prepare too?** Do that as well; it's cheap (M7) and covers cross-builds.

**How:**

1. A host-only shared build of the same SQLite version. From the committed archive: `cc -shared -o libsqlite3_ct.so -Wl,--whole-archive libsqlite3.a -Wl,--no-whole-archive -lm -lpthread` [V, 1.5 MB; linux-x64]. Other platforms need checking: macOS would use `-Wl,-force_load`, and Windows needs a `.dll` from `cl` [neither run, and whether those archives allow it is unknown].
2. **Load with `dlopen` + `dlsym` inside `#run`, never `#library`,** so the final binary stays static [V e06, e38 `readelf -d` shows only libm and libc].
3. Guard everything [V e41]:

```jai
#if BUILD_OS == .LINUX && !IS_CROSS_COMPILING { P :: #import "POSIX"; }
```

   Windows needs `LoadLibraryA`; macOS's branch is the POSIX one, not run. When cross-compiling, or the library is missing, skip with a one-line note [P], not an error: **this check only adds confidence; builds must never depend on it.**
4. Declare `SCHEMA` where the ORM can see it. A module can't see the program's constants, so pass it: `#import "sqlite/orm"(CHECK_SCHEMA = ...)` can't reference program types at import time. **Use an explicit macro parameter or a program-side wrapper:** `checked :: #bake_arguments fetch(schema = SCHEMA)` [P]. This part isn't proven in module form; the experiment had everything in one program. Build this first in stage 5.

**Under `jailint`:** `n38_1` with bad SQL reports 0 errors, so the check simply doesn't run there [V]. `jailsp` not tested; docs say its sandbox refuses foreign calls, so `dlopen` might surface as a trap error. Handle it [R].

**Column types:** `sqlite3_column_decltype` can compare types against struct members for direct columns [R c.jai binds it]. Expressions have none; annotate rather than guess, per sqlx's lesson. Nullability: only warn when `pragma_table_info.notnull` disagrees for direct columns [P].

**Jai features:** `#run`, `dlopen`, `#caller_code`, `compiler_report`, `IS_CROSS_COMPILING`, `BUILD_OS`, `#bake_arguments`.
**Draws on:** sqlx's `query!`, with no server or cache; Jacket Postgres's described queries; rezich's run-time name check.

**Tests,** in a compile-fail harness like `bad.py` in Postgres's tests, or `jacket test` if it has a compile-fail mode (check):

- Good: compiles, no `NEEDED` for the shared lib (`readelf -d`), `ldd` clean.
- Bad column: exact message at the call line.
- Bad syntax: `near "selec": syntax error`.
- Column missing from struct: message.
- Missing shared library: compiles, with a note.
- `-target aarch64-unknown-linux-gnu -check`, `-os windows -check`: pass.
- Check time: 100 queries add under some budget. `-profile_runs` reports per-`#run` cost. Reuse one compile-time connection across calls [P: state across `#run`s, `ct_library` as a global worked in e38].

#### S4. Automatic migration planning (dry run by default)

```jai
plan, err := plan_schema(db, SCHEMA);         // Compares models with sqlite_schema and pragma_table_info. Changes nothing.
for plan.steps print("% %\n", it.kind, it.sql);
//   ADD_COLUMN  ALTER TABLE "accounts" ADD COLUMN "age" INTEGER NOT NULL DEFAULT 18
//   BLOCKED     nick is NOT NULL with no @default
//   DESTRUCTIVE column email would be dropped

err = apply_additive(db, plan);               // Tables, nullable or defaulted columns, indexes. Fails on anything else.
err = apply_plan(db, plan, allow = .DROP_COLUMN | .REBUILD);   // Names the risk.
text := plan_as_sql(plan);                    // Generate an M9 file instead: the recommended production path.
```

Output for V1, V2 and V3 of a model is verified in form [V e28]. Rules:

- **`ADD COLUMN`** when the column is nullable or has a literal `@default`. A `NOT NULL` without default is `BLOCKED`, even though SQLite permits it on an empty table and refuses with rows (`Cannot add a NOT NULL column with default value NULL`) [V e46]. Don't make plans depend on table contents.
- `UNIQUE`, `PRIMARY KEY`, expression defaults cannot be added directly [R, `Cannot add a UNIQUE column` V e46]: rebuild, or for `UNIQUE` a unique index. Default `CURRENT_*` and `(expr)` also need a rebuild [R].
- **Renames are declared:** `email: string; @renamed_from(mail)` gives `RENAME COLUMN`. Never inferred. A note in the model after the rename is applied is fine to leave.
- `DROP COLUMN` fails for key, unique or indexed columns, FKs, and columns used in triggers or views [R]: rebuild.
- **Rebuild** follows SQLite's 12 steps exactly [R]. The steps around the transaction are the ones everyone got wrong:

  ```text
  PRAGMA foreign_keys = OFF  -- Before BEGIN. A no-op inside a transaction.
  BEGIN IMMEDIATE
  read sqlite_schema for the table's indexes, triggers and views
  CREATE TABLE "new_x" ...; INSERT INTO "new_x" SELECT ...; DROP TABLE "x"; ALTER TABLE "new_x" RENAME TO "x";
  recreate them
  PRAGMA foreign_key_check   -- Non-empty aborts.
  COMMIT
  PRAGMA foreign_keys = ON   -- Restored even on failure.
  ```

  Measured on a parent with `ON DELETE CASCADE` children [V e28]:

  | Mode | Children left of 2 |
  |---|---|
  | FKs on | **0** |
  | `foreign_keys = off` inside the transaction | **0** |
  | `defer_foreign_keys = on` | **0** |
  | `foreign_keys = off` before `BEGIN` | **2** |

  Drizzle (#4938, #6621) and TypeORM (#9770) hit this [R]. Refuse to run a rebuild inside an open transaction.
- **Fingerprint.** `#run` hash of the generated DDL per model, stored in an `orm_schema` table [V e28 hash computed]. `check_schema(db, SCHEMA)` at startup costs one lookup and detects drift, as a value. Mismatch: re-plan.
- Compare parsed fields from `pragma_table_info`, not SQL strings, as rezich tried. Whitespace and quoting make text comparisons false-positive [R: sqlite_orm's default-comparison confusion].

**Jai features:** `Type.[...]`, `type_info`, `enum_flags` for permission.
**Draws on:** sqlite_orm `sync_schema_simulate`; Alembic batch; Prisma 8's data-loss consent; rezich's comparison.

**Tests:** V1 with V1: empty plan [V e28]. V2: two ADDs [V e28]. V3: mixed [V e28]. After `apply_additive`, re-planning gives an empty plan. Rebuild with children: 2 of 2 survive; FKs on afterward [V e28 results]. Indexes and triggers survive a rebuild. Failed `foreign_key_check` rolls back. Rebuild inside a transaction refused. Rename keeps data. Fingerprint changes when a note changes.

#### S5. Dynamic query builder

For filters only known at run time (search forms). Everything else uses M5.

```jai
Users: Columns(User);                     // One typed member per field, via #insert in the struct.

q := filter(Users.age > min);
if name_given q = q & (Users.name == name);    // Parentheses needed: `&` binds tighter than `==`.
rows, err := select_dynamic(db, User, q);

// Compile errors, verified:
//   Users.age > "thirty"    -> no `operator >` for `Col(User, s64)` and `string`
//   wrong table             -> argument of type `Expr(Other)` does not match parameter type `Expr(User)`
//   a && b                  -> a value of type Expr(User) cannot be used as a condition
```

Args are `Any` boxed into temp. SQL is text at run time, in temp, and uncached by default. Also: `all_of(...)`, `any_of(...)`, `order_by(q, Users.age, .DESC)`, `limit`.

**Why not make this the main API?** It builds strings and boxes at run time, and needs parentheses. `#code` is smoother and free at run time. Keep this small.

**Status:** `Columns`, `Col`, `Expr`, `>`, `==`, `&` [V e26, n26]. `all_of`, `order_by` [P].

**Jai features:** polymorphic structs, `#insert`, operator overloads, `#symmetric`, `Any`.
**Draws on:** Kysely's composition; Drizzle's `and()` trap (an empty `and()` must not match all: **`select_dynamic` with an empty filter is an error unless `.all`**); sqlpp's dynamic where.

**Tests:** Exact SQL text and bound values. `Users.age > 1 & Users.name == "x"` without parentheses fails to compile (`no operator &`) [V earlier e26 attempt]. Empty builder: `MISUSE`, or `.all` returns everything. Injection via value.

#### S6. Projections

```jai
Contact :: Partial(User, "id, email");       // Real struct; types and notes copied.
rows := select(db, Contact, #code it.age > 3);
```

Only the named columns are read. `insert`/`update` refuse a `Partial` lacking the key [P]. `update(db, contact)` updates only its columns, which is a safe patch form [P]. The table name comes from the parent; `@table` isn't copied automatically, so the ORM reads `T` from the polymorphic parameter [P].

An error in the field list currently reports inside the module (`has no field emial` at the `compiler_report` line) [V n36], since a struct has no `#caller_code`. Improve by validating in the ORM macro.

**Jai features:** `#insert` in struct, poly parameters.
**Draws on:** Jacket's `Partial`; Prisma `select`.
**Tests:** `size_of(Contact) == 24` [V e36]; SQL names only those columns; typo is a compile error [V n36]; `Partial` of `Partial` rejected.

#### S7. JSON columns and custom types

```jai
Prefs :: struct { theme: string; font_size: int; tags: [] string; }
User :: struct { id: s64; @primary_key prefs: Prefs; @json }
select(db, User, #code it.prefs.font_size > 10);   // ("prefs" ->> '$.font_size' > 10)

Money :: struct {
    cents: s64;
    SQL_TYPE :: "INTEGER";
    sql_encode :: (m: Money) -> s64 { return m.cents; }
    sql_decode :: (raw: s64) -> Money { return .{raw}; }
}
```

JSON uses `Extensions/Json` `to_json`/`from_json` [V e29, both toolchains; imports add compile time, so only import when used, e.g. a `#module_parameters` or nested module]. SQLite: `json_extract`, `->>` [V e29]. Consider a STRICT `CHECK (json_valid(x))`.

Codec detection through `#exists(V.sql_encode)` works from generated code in another scope [V e50]. It's **per-type declarations, not user overloads**, since generated code in the module can't see the user's overloads. Vector columns use this hook.

**Tests:** Round-trip; filter by path; invalid JSON read returns an error (not crash); `Money` round-trip [V e50]; a codec with only one of the two procs is a compile error.

#### S8. Interpolated raw SQL

```jai
rows := q(db, User, "select * from users where age > %min and name like %who");
```

`@Interpolates("sql")` makes holes real code: rename and go-to-definition work inside the string [R], and unknown names are errors in the string [V n23]. At compile time turn `%` into `?` [V e23]. **Modulo in SQL needs `%%`** [V e23: `age % 2` became a stray parameter and silently returned 0 rows]; add a compile error when the count of `?` and args differ. Pairs nicely with S3.

Note: uses a Jacket extension [R], and if the project cares about other Jai compilers, this piece is the non-portable one. So are operator-home-module rules ([R] `operator_from_type_module`).

**Tests:** Holes with `.field`, `[i]`, `(expr)`; `'50%'` in a string untouched; `%%`; hole count mismatch.

#### S9. Bulk insert and upsert helpers

`insert_many` in one statement per row in a transaction, using a cached statement; `upsert` (M3). Multi-row `VALUES` isn't worth it on SQLite. **Measure against raw:** expected within 10% [P].

---

### LATER

| ID | Feature | Notes |
|---|---|---|
| **L1** | Ambient connection | `#add_context orm_db: Db; use_database(db, #code {...})` [V e21], with `all(User)`-style overloads and `#bake_arguments` table finders [V e22]. Opt-in module. Default is null, and the call returns `.MISUSE`, not a crash [V e21]. Watch for `@PrintLike`-style warnings on wrappers [V e21]. |
| **L2** | Auto-discovered models | Metaprogram: read `Code_Struct.notes[i].text` in `TYPECHECKED`, then `add_build_string` an `ALL_MODELS` for a `#placeholder` [V e25]. Or run-time `type_table` scan [V e24]. Explicit `SCHEMA` is simpler; this needs users to adopt a metaprogram. |
| **L3** | Vector columns | See [section 7](#7-vector-columns). |
| **L4** | One-statement nesting | Drizzle's `json_group_array` subqueries for a read-model struct. Only if someone needs it. |
| **L5** | Column pruning in `each` | Jacket Postgres reads the loop body and selects only the fields used [R]. Doable with `compiler_get_nodes(body)`, [P]. Worthwhile for wide tables; adds macro cost. |
| **L6** | Query log and tracing | `set_query_log(db, proc)`: SQL, duration, `#caller_location` when given through a proc [V e33]; `sqlite3_trace_v2` [V e27]. `explain(db, ...)` returning `EXPLAIN QUERY PLAN`. |
| **L7** | Generated columns, views as read-only models, triggers | `@generated(expr)`, `@view`. |
| **L8** | `load_through` many-to-many; composite-key FKs | Keep explicit. |
| **L9** | FTS5 model helpers | The binding has FTS5, and `examples/notes.jai` shows the shape. |
| **L10** | `orm schema print` | Generates a Jai struct from an existing DB, like `print-schema`. Handy for adoption. |

### Optional additive fixes to `sqlite/module.jai`

None are required, since generated code can cast. They would still help raw users. Each is additive; confirm with the existing tests.

- `bind_any`: handle `.VARIANT` by recursing on `variant_of`, so `Email`-type values bind [V e29 shows today's `MISMATCH`].
- `read_column`: read `[N] u8`, since today it stays zero silently [V e29].
- Make `row_as`'s silent skips visible in docs.

---

## 7. Vector columns

`docs/research/sqlite-vector.md`, from the parallel agent, did not exist when this was written. Re-check it, and let it override anything here about extensions.

What the ORM can promise without knowing its conclusions [V e43, without any extension]:

```jai
Vector :: struct(N: int) { v: [N] float32; }

Doc :: struct @table(docs) {
    id: s64; @primary_key
    embedding: Vector(384);
}

// Filter stub, resolved by the extension or a Jai function registered with create_function:
near := select(db, Doc, order_by = #code vec_distance(it.embedding, query), limit = 10);
```

- **Storage:** a BLOB of little-endian float32, length `N * 4`, with `CHECK (length(embedding) = N*4)`. Generated by the codec hook (S7): `Vector` is a type with `sql_encode`-style members. Reads check length [V e43: wrong length gives `CONSTRAINT`; `read_vector` returned `ok=false` path exists].
- **Distance without an extension** works today: `create_function(db, "vec_l2", ...)`, brute force, and `ORDER BY` on it returned nearest first [V e43: `id 1 d=0`, `id 3 d=0.141421`].
- **Filter integration:** allow stubs declared by other modules. The walker needs a way to learn that `vec_distance` has an SQL form; a note on the stub (`@sql_function(vec_distance)`) is the clean design [P]. Until then, `sql("vec_distance(%(it.embedding), %query)")` as an escape.
- **Index:** a member note `@vector_index(...)`, whose DDL (virtual table or index) is delegated to whatever the report picks. If it's a virtual table, the ORM needs "not a plain table" handling in `create_table` and the planner: skip the rebuild, and treat `INSERT` as a normal path but with a shadow-table rowid.
- **Binding constraint:** the build sets `SQLITE_OMIT_LOAD_EXTENSION` [R README], so an extension can't load at run time. It has to be compiled in, which affects S3's shared build too; build both from one source list.
- **Interaction with S3:** a query using the extension's functions prepares only if the compile-time SQLite has them. Register stub SQL functions, or skip the check per-query with a flag.

Tests: round-trip `Vector(3)`; wrong length rejected [V e43]; `ORDER BY` on distance returns known order; 0-length rejected; endianness documented for big-endian targets (the experimental s390x target exists [R]).

---

## 8. Compile-time and code-size implications

**Measured** [V, release toolchain, this 32-core machine, `scale/`]. Programs have M models with 8 members; per model, one create, one insert and 5 selects, so 7 calls. "Thin" is the proposed shape, where rows are read by one per-model procedure (`orm_proto.jai`). "Inline" repeats row loops in each macro (`orm_proto_inline.jai`, the state at the time of the first runs).

| Program | Compile | `-check` only | Executable |
|---|---|---|---|
| `#import "sqlite"` only | 0.12 s | - | 2.11 MB |
| Raw SQL, 10 models, 70 calls | 0.14 s | - | 2.36 MB |
| ORM thin, 10 models | 0.20 s | 0.12 s | 2.60 MB |
| ORM inline, 10 models | 0.30 s | - | 2.67 MB |
| Raw SQL, 50 models, 350 calls | 0.18 s | - | 3.01 MB |
| ORM thin, 50 models | 0.56 s | 0.35 s | 3.91 MB |
| ORM inline, 50 models | 0.77 s | - | 4.28 MB |
| Raw SQL, 200 models, 1,400 calls | 0.23 s | 0.09 s | 5.48 MB |
| ORM thin, 200 models | 2.69 s | 1.34 s | 8.84 MB |
| ORM inline, 200 models | 5.71 s | - | 10.35 MB |

Inline rows are best of 3. Thin rows are single runs. `scale/gen.py` and `scale/measure.sh` regenerate programs; to rerun inline numbers, point the generated `#load` at `orm_proto_inline.jai`.

Interpretation:

- **Executable:** about 34 KB per model with 5 selects (thin), against 17 KB raw. About 2-3 KB per select site. Fine for real programs; a program with 200 tables has other concerns.
- **Compile:** about 2 ms per call site at small sizes. Compile-time evaluation was only 1.1 s of the inline 200-model run (3,648 `#run`s, 9.4M steps, `-profile_runs`) [V]. So most cost is checking and code generation of inserted code, not the interpreter. Keep inserted code small.
- **Slightly superlinear:** 4x models gives 4.8x time for thin and 7.4x for inline. Worth watching. Check for quadratic behavior in the builder, since the prototype recomputes `columns_of` everywhere. Cache column lists per `T` as a constant.
- **Compare:** TS ORMs have editor slowdowns at 40 tables; Diesel saw 39 s vs 17 min from one impl (#2480). We have a small, measured linear-ish cost and no type-explosion mechanism, since no giant schema type exists. Costs are per query used, not per table width.

Rules for the builder:

1. **Macros contain only:** a constant SQL, parameter locals, the shadow check, binds, and a call to one per-model procedure.
2. Per-model code is generated once, in polymorphic procedures, by `$T`.
3. Don't `#import "Compiler"` in a way that lands in programs not using `Code`. Importing `Compiler` and `Program_Print` was part of all ORM rows above. Base compile is unchanged for programs not importing `sqlite/orm`, since it's a separate module.
4. `Extensions/Json` only if `@json` is used. The cost isn't measured.
5. S3 costs one `open` and one `exec` of the DDL per `#run` unless the connection is reused. Reuse it. Not measured at scale; put a budget in CI.
6. `-run_budget` default is 1 billion steps, and the editor's is 100 million [R]. A 200-model program used 9.4M.
7. Run time: generated reader 3.7x faster than `row_as` [V e40]; shadow check costs one local bool and one branch per call in unoptimized builds, and should fold away in optimized builds [P].

---

## 9. Suggested build order

Each stage can be tested and merged alone. Every stage must pass on **both toolchains** (`export PATH=/projects/jai-bindings/jacket/target/release:$PATH JAIC_STDLIB=/projects/jai-bindings/jacket/stdlib` for the checkout) and keep existing tests green. The module is `sqlite/sqlite/orm/module.jai`, with tests in `sqlite/sqlite/orm/tests/` (check `jacket test` picks them up via `paths = ["sqlite"]`) and an example in `sqlite/examples/orm.jai`. Add a README section in each stage.

**Restrictions from the toolchain:** use no `return,invoker` or `#scope_caller` (release can't parse them; V n47, e47). Use backticks, only in module files (V e48).

| Stage | Contents | Merge test |
|---|---|---|
| **0. Skeleton** | Module folder, import path, `Nullable`, `Id`, note parser, `model_columns`. No SQL. Check plain import next to `blake3` (it has `update`) and the all-bindings `demo/`. | Column metadata tests; `demo` still builds. |
| **1. Schema** | M1 validation, M2 `create_table(s)`, `check_model`, compile-fail harness. | Exact DDL text; `pragma_table_info` round-trip; compile-fail cases. |
| **2. CRUD** | M4 reader and binder, M3 `insert`, `find`, `update`, `delete`, M6 ownership, M10 values, M7 `fetch`. | Round-trip table for every type; counting-allocator tests; existing API unchanged. |
| **3. Filters** | M5 walker and shadow check; `select`, `each`, `update_where`, `delete_where`, `count`; M8 transactions. | SQL text assertions; compile-fail set; injection test; `scale/` under budget. |
| **4. Migrations** | M9 embedded migrations; S4 planner, additive apply, and the rebuild. | Cascade survival; re-plan is empty; edited file refused. |
| **5. Compile-time check** | S3: shared-library build tool, `dlopen`, guards, schema passing, graceful skip. **Solve `SCHEMA` access from a module first.** | `readelf -d` clean; cross `-check`; bad SQL fails at the call line; with library absent, a clean build. |
| **6. Performance and relations** | S1 cache, S2 `load_many`, `load_one`, S9. | `prepares == 1`; nested identical `each`; statement counts; 40k parents. |
| **7. Extras** | S5, S6, S7, S8, vector hook per the other report. | Per feature above. |
| **8. Later** | L-items on demand. | |

Stages 0-3 make a useful release on their own. Stage 4 makes it safe for real data. Stage 5 is the standout feature and could come earlier if the user prefers.

---

## 10. Decisions for the user

1. **Who pays for the compile-time SQLite library (S3)?** Options:
   - Commit a shared build per platform (about 1.5 MB on linux-x64).
   - Build on demand from the static archive with `cc`, which needs `cc` (already required for linking on Linux).
   - Opt-in only.

   *Recommendation:* build on demand, skip quietly if unavailable. Windows and macOS are unverified.
2. **Ownership default.** `context.allocator` for ORM results (my recommendation; survives resets, and `,, temp` is cheap), or temp to match `query_*`.
3. **Plain names `select`, `insert`, `update`, `delete`, `find`, `each`.** They resolve by overload next to `blake3`'s `update` per the language rules [R], but this isn't tested with all bindings. They also need a plain or `using` import. Alternative: prefix (`orm_select`). *Recommendation:* plain names, tested in stage 0.
4. **STRICT tables by default** (recommended), with `@not_strict`.
5. **Should automatic migration apply be offered for production?** `apply_additive` at startup only adds things, but some teams will want generated files only. *Recommendation:* offer both; docs lead with files.
6. **Forward-only migrations** (recommended, like Jacket's Postgres), or add down files.
7. **Strict NULL read into non-nullable members:** an error in ORM reads (recommended), with cost to measure.
8. **Jacket-specific features.** `@Interpolates` and the type-home operator lookup don't exist in other Jai compilers [R]. The bindings are explicitly built with Jacket, so I assumed that's fine.
9. **Licensing.** Jacket's Postgres ORM is a close model, and the builder is told to treat it as ideas only, since it is AGPL with a runtime exception. Confirm that reading is right if anyone wants to reuse code directly. (Jacket's `stdlib/LICENSE.md` now also offers MIT or Apache-2.0.)

---

## 11. Known gaps in this research

- macOS and Windows were not run. Cross `-check` covered the guard file only (`e41`), not the whole design.
- `jailsp` not run with `dlopen`. Linting behavior is observed, not explained.
- `run_command` failure (`e07`) was not root-caused; it may work under `#run,stallable` or a metaprogram, but `dlopen` makes that unnecessary.
- Compile-time numbers come from one machine with other agents running, and thin rows from single runs. Treat them as ratios.
- SeaORM query typing, and Kysely's and TypeORM's statement handling, weren't researched. Several ORM claims are through a summarizer; Appendix A flags snippets.
- The real `sqlite` module's layout was tested through a stand-in (`layout/fakesql`). Stage 0 must confirm it, including copying the module to `modules/`.
- The prototype's `orm_proto.jai` is a proof, without M6's allocator rules, `delete`, aggregates, or composite keys.

---

## Appendix A: sources

Read through a summarizing fetcher unless noted. "(snippet)" means seen in search results only.

**SQLite:** [N+1](https://www.sqlite.org/np1queryprob.html), [ALTER TABLE and 12 steps](https://www.sqlite.org/lang_altertable.html), [pragma](https://www.sqlite.org/pragma.html).

**Drizzle:** [schema](https://orm.drizzle.team/docs/sql-schema-declaration), [goodies](https://orm.drizzle.team/docs/goodies), [RQB](https://orm.drizzle.team/docs/rqb), [dialect source](https://raw.githubusercontent.com/drizzle-team/drizzle-orm/main/drizzle-orm/src/sqlite-core/dialect.ts), [generate](https://orm.drizzle.team/docs/drizzle-kit-generate), [push](https://orm.drizzle.team/docs/drizzle-kit-push), [perf](https://orm.drizzle.team/docs/perf-queries), issues [#800](https://github.com/drizzle-team/drizzle-orm/issues/800), [#4938](https://github.com/drizzle-team/drizzle-orm/issues/4938), [#5636](https://github.com/drizzle-team/drizzle-orm/issues/5636), [#6621](https://github.com/drizzle-team/drizzle-orm/issues/6621), [#6625](https://github.com/drizzle-team/drizzle-orm/issues/6625) (snippet).

**Prisma:** [schema](https://www.prisma.io/docs/orm/prisma-schema/overview), [raw queries](https://www.prisma.io/docs/orm/prisma-client/using-raw-sql/raw-queries), [client reference v7](https://www.prisma.io/docs/orm/v7/reference/prisma-client-reference), [shadow DB](https://www.prisma.io/docs/orm/prisma-migrate/understanding-prisma-migrate/shadow-database), [null and undefined](https://www.prisma.io/docs/orm/prisma-client/special-fields-and-types/null-and-undefined), [release status](https://www.prisma.io/docs/prisma-orm/release-status), [database policies, Prisma 8](https://www.prisma.io/docs/orm/migrations/database-policies), [#29011](https://github.com/prisma/prisma/issues/29011).

**Kysely:** [types](https://kysely.dev/docs/generating-types), [relations recipe](https://kysely.dev/docs/recipes/relations), [migrations](https://kysely.dev/docs/migrations).

**TypeORM:** [entities](https://typeorm.io/docs/entity/entities), [eager and lazy](https://typeorm.io/docs/relations/eager-and-lazy-relations), [why migrations](https://typeorm.io/docs/migrations/why), [#9770](https://github.com/typeorm/typeorm/issues/9770), [1.0 post](https://typeorm.io/blog/typeorm-1-0/).

**SQLAlchemy and friends:** [relationship loading](https://docs.sqlalchemy.org/en/20/orm/queryguide/relationships.html), [connections and cache](https://docs.sqlalchemy.org/en/20/core/connections.html), [Alembic batch](https://alembic.sqlalchemy.org/en/latest/batch.html), [autogenerate](https://alembic.sqlalchemy.org/en/latest/autogenerate.html), [SQLModel multiple models](https://sqlmodel.tiangolo.com/tutorial/fastapi/multiple-models/), [SQLModel #52](https://github.com/fastapi/sqlmodel/issues/52), [Python sqlite3](https://docs.python.org/3/library/sqlite3.html), [Django QuerySet](https://docs.djangoproject.com/en/5.2/ref/models/querysets/).

**C++:** [sqlite_orm README](https://raw.githubusercontent.com/fnc12/sqlite_orm/dev/README.md), [sync_schema wiki](https://github.com/fnc12/sqlite_orm/wiki/storage_t::sync_schema), [FAQ](https://github.com/fnc12/sqlite_orm/wiki/FAQ), [PR #1492](https://github.com/fnc12/sqlite_orm/pull/1492), [#499](https://github.com/fnc12/sqlite_orm/issues/499), [#1543](https://github.com/fnc12/sqlite_orm/issues/1543), [sqlpp11](https://raw.githubusercontent.com/rbock/sqlpp11/main/README.md), [sqlpp23 NULL](https://raw.githubusercontent.com/rbock/sqlpp23/main/docs/null.md), [sqlpp23 #100](https://github.com/rbock/sqlpp23/issues/100), [ODB manual](https://www.codesynthesis.com/products/odb/doc/manual.xhtml), [ODB README](https://raw.githubusercontent.com/codesynthesis-com/odb/master/README.md), [SOCI types](https://soci.sourceforge.net/doc/master/types/), [SOCI indicators](https://soci.sourceforge.net/doc/master/indicators/). C++26 reflection is young: besides #1492, only small projects like [reflect](https://github.com/swordfatih/reflect), and sqlpp's work is [parked](https://github.com/rbock/sqlpp23/issues/100).

**Rust:** [Diesel docs](https://docs.rs/diesel/latest/diesel/), [relations guide](https://diesel.rs/guides/relations.html), [getting started](https://diesel.rs/guides/getting-started.html), [statement cache source](https://raw.githubusercontent.com/diesel-rs/diesel/main/diesel/src/connection/statement_cache/mod.rs), [#2480](https://github.com/diesel-rs/diesel/issues/2480), [SeaORM select](https://www.sea-ql.org/SeaORM/docs/basic-crud/select/), [entity loader](https://www.sea-ql.org/SeaORM/docs/relation/entity-loader/), [sqlx README](https://raw.githubusercontent.com/launchbadge/sqlx/main/README.md), [sqlx FAQ](https://raw.githubusercontent.com/launchbadge/sqlx/main/FAQ.md), [sqlx #1598](https://github.com/launchbadge/sqlx/issues/1598), [query! docs](https://docs.rs/sqlx/latest/sqlx/macro.query.html).

**Jai:** `jacket/docs/postgres/{orm,typed-queries,migrations,schema,design}.md`, `jacket/docs/metaprogramming/*`, `jacket/docs/language/{interpolates,context,macros-and-custom-iteration,operator-overloading,rejected-constructs}.md`, `jacket/docs/compiler/{compile-time-limits,compile-time-host-execution}.md`.

## Appendix B: experiment index

All in `/projects/jai-bindings/.scratch/sqlite-orm/`.

| File | Shows |
|---|---|
| `run.sh` | Runner for both toolchains. |
| `orm_proto.jai`, `orm_proto_inline.jai` | Prototype; see the licensing note at the top. |
| `e01_notes` | Notes through `type_info`. |
| `e02_static_run`, `e03_interp_static` | `#run` and `-interp` against the archive fail. |
| `e04_ct_sqlite`, `e04_lib`, `ctlib/` | `#library` on a shared build: works, but adds `NEEDED`. |
| `e05_ct_checked_query`, `e05b_ct_checked_broken` | Error at the call site. |
| `e06_ct_dlopen` | `dlopen` in `#run`, no `NEEDED`. |
| `e07_ct_subprocess`, `sql_checker` | `run_command` in `#run` fails. |
| `e10_model`, `n1_bad_column`, `n2_bad_type`, `n3_bad_param_type`, `n4_unsupported`, `n5_bare_ident`, `n6_nonmodel` | Model, DDL, CRUD, filters, `each`, and bad-filter cases. |
| `e11_shadow_typecheck`, `n11`-`n15`, `n16_if_false` | Backtick shadow attempt (its negative cases all stop at the redeclared `it`, which is the finding), and the `if false` finding. |
| `n7_bad_enum`, `n8_non_bool`, `n9_string_gt_int` | The working shadow check, through `orm_proto.jai`. |
| `e20_database_as` | `using #as` and cache timing. |
| `e21_context`, `e22_bake`, `e23_interpolate`, `n23` | Context, bake, interpolation. |
| `e24_registry`, `e25_message_loop`, `meta/app.jai` | Model discovery. |
| `e26_typed_columns`, `n26_*` | Run-time builder. |
| `e27_relations`, `e27b_file` | N+1 against `load_many`. |
| `e28_migrate`, `migrations/` | Embedded migrations, diff, FK trap. |
| `e29_values` | Value-type behavior. |
| `e30_alloc` | Ownership. |
| `e32_layout`, `e32b_namespaced`, `layout/` | Module layout. |
| `e33_macros`, `n33` | Transaction block, log, multi-return. |
| `e36_partial`, `n36` | Projections. |
| `e38_ct_model_check`, `n38_*` | The full compile-time check. |
| `e40_read_speed` | `row_as` against generated. |
| `e41_cross_guard` | Guards for cross-compiles. |
| `e42_cache_reentrancy` | Why `stmt_busy` is needed. |
| `e43_vector` | Vector column with no extension. |
| `e44_update_delete`, `n44_*` | `set` and required `where`. |
| `n45_bad_note` | Mistyped note. |
| `e46_sqlite_rules` | ALTER rules on 3.54.1. |
| `e47_scope_caller`, `n47_return_invoker`, `e48_backtick_lib` | Spellings that differ by toolchain. |
| `e49_defaults` | Defaults, auto keys, upsert. |
| `e50_codec` | Custom type codecs. |
| `scale/` | Generator and measurements. |

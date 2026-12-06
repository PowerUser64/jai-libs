# Vector search for the SQLite binding: research and recommendation

Time-sensitive facts were checked on 2026-12-05. Evidence labels:

- **[ran]**: I ran it here.
- **[read]**: I read it in a primary source (repo, release page or official docs) but did not run it.
- **[inferred]**: my conclusion from the above.

Nothing under `sqlite/` was changed, and nothing was committed. Scratch work is in `/projects/jai-bindings/.scratch/sqlite-vector/`, and the paths below are relative to it.

## 1. Summary

**Recommendation: `vec1`, the SQLite project's own extension.** It was not in the original candidate list. It is public domain, one C file with no dependencies, and lives in the SQLite source tree at `ext/vec1/vec1.c`. It has exact modes and a real ANN index (IVF with product quantization). It selects AVX2 at run time on x64 and uses NEON on ARM, and upstream ships an MSVC makefile.

Use `index:"flat"` (exact, no training) up to about 100,000 vectors at 384 dimensions, and a trained ANN index above that. Section 4 has the numbers behind that line.

Three things to accept with it:

1. **It is version 0.8 and unreleased in spirit.** Its authors list testing as a roadmap item, and memory-safety fixes were still landing on the day I checked. The copy in the 3.54.1 tag misses them, so I recommend pinning a newer `vec1.c`.
2. **ANN needs training, and recall depends heavily on the data.** On real embeddings I measured 0.98 recall only with generous settings, and on deliberately hard synthetic data it fell to 0.73 (1M vectors, tested settings) or lower. Each application has to measure recall.
3. **It is float32 only, with L2 and cosine only.** There are no int8 or bit vectors and no dot product.

**Proof of concept: passed.** vec1 plus the unmodified committed SQLite object, driven from Jai through the unmodified binding, matched independently computed distances on linux-x64 and on linux-arm64 under QEMU. The archive grows 7.5–19%. The binding's 49 tests and the all-bindings integration test pass with the merged archive. A program that never registers vec1 links none of it.

## 2. Candidates

| | **vec1** | **sqlite-vec** (upstream) | **sqlite-vec** (vlasky fork) | **sqlite-vector** | **libSQL vectors** | **vectorlite** | **sqlite-vss** |
|---|---|---|---|---|---|---|---|
| Repo | [sqlite.org/vec1.html](https://sqlite.org/vec1.html), `ext/vec1` | asg017/sqlite-vec | vlasky/sqlite-vec | sqliteai/sqlite-vector | tursodatabase/libsql | 1yefuwang1/vectorlite | asg017/sqlite-vss |
| License | Public domain (file header) | MIT or Apache-2.0 | Same | Apache-2.0 since 2026-09-10; **Elastic 2.0 before that** | MIT | Apache-2.0 | MIT |
| Latest release | 0.8, inside SQLite 3.54.1 | Stable v0.1.9 (2026-03-31); v0.1.10-alpha.4 (2026-05-18) | v0.2.9-alpha (2026-11-09) | 1.2.0 (2026-11-01) | libsql crate 0.10.0 (2026-10-13 commit) | v0.2.0 (2024-08); repo says 0.3.0 | v0.1.2 (2023-08) |
| Latest commit | 2026-12-05, in a run of fixes | **2026-05-18**, 7 months ago, with open PRs and bug reports | 2026-12-01 | 2026-11-30 | 2026-11-07 | 2026-12-03 | 2024-05; README says not in active development |
| Maintainer | SQLite team (Dan Kennedy posts the updates) | One person, quiet since May | One person; README calls it a temporary fork | A company, SQLite Cloud | Turso, who steer new projects to their Rust rewrite | One person | Abandoned for sqlite-vec |
| Language, deps | C, none | C, none | C, none | C, none (vendored fp16 header) | C inside a SQLite fork, 3.47.0 base | **Rust** + C++ (hnswlib, Highway), vcpkg, CMake | **C++, Faiss**, BLAS, OpenMP |
| Static link | [ran] Yes: `VEC1_STATIC` | [ran] Yes: `SQLITE_CORE` | [ran] Yes | [ran] Yes: `SQLITE_CORE` | Replaces SQLite, not an extension | `cdylib` only [read] | Hard, large [read] |
| Global symbols added | [ran] **3** | [ran] 101 | [ran] 109 | [ran] 137, including generic names like `run_cpuid` | Not measured | Not measured | Not measured |
| MSVC | Makefile.msc, Windows threads [read]; not run | Release CI uses an MSVC prompt [read] | Same, with MSVC align and cpuid fixes [read] | **Not as is**: CI uses make and gcc. `distance-cpu.c` includes `<cpuid.h>` even for `_M_X64`, and it uses `strcasecmp` with no mapping [read] | Not assessed | Yes [read] | No: releases are Linux and macOS x64 [read] |
| All five platforms | C compiles for all four non-Windows and for mingw [ran] | Release jobs for all five [read] | Likely as upstream [inferred] | Yes via gcc/clang; MSVC needs a patch | Not assessed | **No**: no Intel macOS, no Linux arm64 [read] | No |
| x64 SIMD | **Run time**: compile twice, AVX2 or scalar. No AVX-512 yet | **Compile time**: `-mavx -mavx2` for the whole file, so a binary needs AVX2 | Run time, per-function target attributes [read] | Run time: AVX-512, AVX2, SSE2; per-file flags | Not assessed | Run time via Highway [read] | Via Faiss |
| ARM SIMD | NEON | NEON by flag | NEON by flag | NEON | Not assessed | Highway | Via Faiss |
| Index | Exact `none`, exact `flat`, **IVF** with PQ, OPQ, BQ or no compression | Stable: exact. Alpha: rescore, DiskANN, gated IVF | Exact | Exact, and a **full scan of quantized vectors**. No sub-linear index | DiskANN | HNSW in memory; experimental DiskANN | Faiss |
| Scale limits | 2–4096 dimensions; 2–65536 buckets; K up to 2^25 [read]. Published runs to 1.28M | 8192 dimensions; linear time | Same | Linear; author's table is 1M × 768 | Not measured | HNSW needs `max_elements` up front, and writes are not transactional [read] | Faiss index capped at 1 GB [read] |
| Metrics | L2 (squared), cosine | L2, L1, cosine, Hamming | Same | L2, squared L2, cosine, dot, L1, Hamming | Cosine, L2 [inferred from test suite] | L2, cosine, inner product | Faiss metrics |
| Vector types | float32 | float32, int8, bit | Same | float32, float16, bfloat16, int8, uint8, 1-bit | float32, float64, float16, bfloat16, float8, 1-bit (source files) | float32, float16, bfloat16 | float32 |
| Quantization | PQ, OPQ, binary | Scalar and binary functions; rescore in alpha | Scalar and binary functions | INT8, UINT8, 1BIT, TurboQuant 2–4 bit | Neighbour compression | float16 storage | Faiss |
| Filters | Metadata columns (0–255) checked inside the search; streaming | Metadata, partition and auxiliary columns | Same, with fixes | Plain SQL join, streaming | SQL join | `rowid in (...)` | Rowid |

Also checked:

- **USearch** has no SQLite integration in its current tree, and its README doesn't mention one [read].
- The newer small projects I found (hybrilite, Graft, horosvec) are applications or have very little use, so I did not treat them as serious options.

### How each looks from SQL

```sql
-- vec1: a virtual table used as a table-valued function
CREATE VIRTUAL TABLE docs_vec USING vec1(vector, category);
INSERT INTO docs_vec(cmd, arg) VALUES('rebuild', '{index:"flat", distance:"cos"}');
INSERT INTO docs_vec(rowid, vector, category) VALUES(?, ?, ?);   -- a blob of float32
SELECT rowid, distance FROM docs_vec(:q, '{K:10}') WHERE category = 3;

-- vec1 ANN: train, build, then rerank by true distance
INSERT INTO docs_vec(cmd, arg)
  SELECT 'rebuild', vec1_train(vector, '{nbucket:1000, quantizer:"opq", codesize:64, distance:"cos"}') FROM docs_vec;
WITH c AS (SELECT rowid r, vector v FROM docs_vec(:q, '{K:100, nprobe:0.2}'))
  SELECT r FROM c ORDER BY vec1_cos_distance(:q, v) LIMIT 10;

-- sqlite-vec
CREATE VIRTUAL TABLE t USING vec0(embedding float[384] distance_metric=cosine);
SELECT rowid, distance FROM t WHERE embedding MATCH :q AND k = 10;

-- sqlite-vector: an ordinary table
SELECT vector_init('t', 'embedding', 'dimension=384,type=FLOAT32,distance=COSINE');
SELECT vector_quantize('t', 'embedding', 'qtype=INT8');
SELECT id, distance FROM vector_quantize_scan('t', 'embedding', :q, 10);

-- libSQL: a fork's own syntax
CREATE TABLE t(v FLOAT32(3));
CREATE INDEX t_idx ON t(libsql_vector_idx(v));

-- vectorlite
CREATE VIRTUAL TABLE t USING vectorlite(e float32[384], hnsw(max_elements=100000));
SELECT rowid, distance FROM t WHERE knn_search(e, knn_param(:q, 10));
```

## 3. Measurements

**Setup [ran].** AMD Ryzen AI MAX+ 395, single-threaded queries, median of 100 queries (20 on the 100k synthetic runs). Ground truth is float64 brute force in C. Everything was compiled with gcc and linked to the same SQLite 3.54.1 object built with the binding's options. Training used 8 threads. One machine and a short run: treat small gaps as ties. The code is `poc/bench/bench.c` and the raw output is `poc/bench/out-*.txt`.

### Real embeddings: nytimes-256-angular, 289,861 vectors, 256 dimensions, cosine

This dataset, from ann-benchmarks, is hard for quantizers.

| Engine and settings | ms/query | Recall@10 |
|---|---:|---:|
| vec1 flat (exact) | 53–55 | 0.999 |
| sqlite-vec fork (exact) | 113 | 1.000 |
| sqlite-vec 0.1.9, no AVX flags (exact) | 102 | 1.000 |
| sqlite-vector full scan (exact) | 105 | 0.999 |
| vec1 OPQ32, K=100, nprobe 0.08 | 0.63 | 0.823 |
| vec1 OPQ32, K=300, nprobe 0.20 | 1.67 | 0.887 |
| vec1 OPQ64, K=100, nprobe 0.20 | 1.90 | 0.904 |
| vec1 OPQ64, K=100, nprobe 0.35 | 3.17 | 0.935 |
| vec1 OPQ64, K=100, nprobe 0.50 | 4.29 | 0.958 |
| vec1 OPQ64, K=100, nprobe 0.75 | 6.19 | 0.978 |
| vec1 uncompressed IVF, nprobe 0.20 | 14.4 | 0.915 |
| sqlite-vector INT8, preloaded | 5.73 | 0.985 |
| sqlite-vector INT8, streamed (30 MB) | 19.3 | 0.985 |

The 0.999 on the exact rows is probably float32 ties or rounding against the float64 truth [inferred]. Build costs: vec1 OPQ32 took 10–13 s and OPQ64 took 20–22 s, growing the database from 301 MB to about 410 MB. sqlite-vector quantizing took 1.2 s, growing 397 MB to 473 MB.

### Synthetic, 384 dimensions, L2

The data is isotropic Gaussian noise around 64 centres. It is close to the worst case for any quantizer, so it says little about real embeddings.

| Engine and settings | 100k: ms, recall | 1M: ms, recall |
|---|---:|---:|
| vec1 flat, AVX2 | 26, 1.000 | 213, 1.000 |
| vec1 flat, scalar | 52, 1.000 | not run |
| sqlite-vec 0.1.9, AVX build | 30, 1.000 | not run |
| sqlite-vec 0.1.9, no AVX | 52, 1.000 | not run |
| sqlite-vec fork | 30, 1.000 | 250, 1.000 |
| sqlite-vector full scan | 42, 1.000 | 575, 1.000 |
| vec1 OPQ32, K=300, nprobe 0.20 | 0.81, 0.780 | 3.45, 0.332 |
| vec1 OPQ64, K=300, nprobe 0.20 | not run | 6.69, 0.732 |
| sqlite-vector INT8, preloaded | 1.43, 0.965 | 11.8, 0.951 |
| sqlite-vector INT8, streamed | 8.92, 0.965 | 75.6, 0.951 |

More results:

- **Single-cluster data, 100k (the hardest case):** vec1 OPQ32 reached 0.31 recall at K=300, nprobe 0.20. sqlite-vector INT8 reached 0.94.
- **Scalar training** was 4.5 times slower: 26 s against 5.8 s.
- **No extension:** a Jai `create_function` distance on uniform random data at 100k × 384 took 210 ms unoptimized and 71 ms with `-o`. It works, but it is about 3–8 times slower than vec1 flat and is single-purpose.
- **sqlite-vec alpha DiskANN**, binary quantizer, default settings, 100k: insert took 97 s, the database was 617 MB, 1.0 ms per query, **recall 0.000**. It does find neighbours in a small sanity test, so this may be a tuning or data effect, and I did not investigate further. I stopped the same test on nytimes after 8.6 minutes because the insert had not finished, so there is **no real-data DiskANN result**.

Upstream's own vec1 benchmarks on 0.7 [read, [vec1bench](https://sqlite.org/vec1bench.html)] show recall@10 of about 0.95–0.99 at K=100–300 with nprobe 32–64 of 1024 buckets, on sift, CLIP, DINO and mxbai datasets of 0.77–1.28M vectors. That is far better than my synthetic data, and it suggests nytimes and my Gaussian data are unfavourable cases. I did not reproduce those runs.

## 4. Recommendation and where the line falls

**Use vec1.** The reasons, in order of weight:

1. **It fits this repo's constraints best.** One C file, three global symbols, public domain, an explicit MSVC path and run-time x64 dispatch. Nothing else in the table has all of these. It also belongs to the same project as the library the binding wraps, so its future is tied to SQLite's rather than to one person or one company.
2. **Exact search is the fastest I measured**, by a small margin on L2 and by about 2× on real cosine data, and needs no training or extra step.
3. **It has a real sub-linear index**, which sqlite-vec stable and sqlite-vector lack. Its index is updated by ordinary inserts, deletes and transactions [ran for flat mode; read for ANN].

| Data size (384 dimensions, AVX2) | Use | Expect |
|---|---|---|
| Under about 5,000 | Default `none` or `flat` | Effectively instant; upstream also suggests exact here |
| Up to about 100,000 | `flat` | Under about 30 ms exact, or about 50 ms without AVX2. **Most uses stop here** |
| 100,000 to about 2M | Trained IVF + OPQ64, K=100+, always rerank; measure recall against `flat` | 1–7 ms on my data. Beyond 1.3M nobody I read has published vec1 numbers |
| Beyond that | Not tested; consider a dedicated vector store | Unknown |

Scan time scales with dimensions times rows, so divide the row limits by 4 for 1536 dimensions [inferred].

**Honest trade-offs against the alternatives:**

- **sqlite-vector beat vec1 ANN on recall robustness.** It reached 0.94–0.985 on every dataset without training, while vec1 ranged from 0.31 to 0.98. At 1M it was a good choice if recall matters more than latency. It also uses ordinary tables, which suits an ORM. I still rank it second because it needs an MSVC patch, a full `vector_quantize` again after writes [read, API.md], per-connection `vector_init`, 137 global symbols and a license that changed only three months ago. **If your workload is 100k–2M vectors, read-mostly, and needs recall above 0.95 on unknown data, choose sqlite-vector instead.** Both store plain float32 blobs, so moving between them means re-inserting and nothing more.
- **sqlite-vec has the most users and the richest column types and filters.** But upstream has been quiet since May with correctness bugs open: ghost rows after a failed insert (#333), L2 overflow to Infinity (#334, #335), and non-finite values sorting first (#325). Its stable release is exact-only, and it needs AVX2 at compile time. The fork fixes much of this but describes itself as temporary. Choose it only if you need int8 or bit vectors or partition keys.
- **libSQL** would replace SQLite 3.54.1 with a 3.47.0-based fork, and vectorlite and sqlite-vss fail the platform or dependency constraints.

**Known weaknesses of vec1 to plan for:**

- No dot product, integer or bit vectors. Normalized vectors with cosine cover most dot-product uses [inferred].
- Rerank is the caller's job, and without it recall is poor: 0.65 at K=10 against 1.0 at K=100 in the PoC. The Jai API should do this by default.
- A filter that vec1 cannot evaluate inside the search can silently return fewer rows [read]. `WHERE in_stock` and `WHERE in_stock = 1` behave differently.
- The `distance` column on a compressed index is approximate [read].

## 5. Proof of concept

**Build (`poc/build_zig.sh`).** I extracted `sqlite3.o` unchanged from the committed `libsqlite3.a` and added the vec1 objects, so SQLite itself is byte-identical. The objects were cross-built with zig, as the committed archives are.

```sh
# x64 platforms: two objects, and only the second gets AVX2
COMMON="-c -O3 -fPIC -fno-sanitize=undefined -g0 -DNDEBUG -D__STRICT_ANSI__ -DVEC1_STATIC -Dsqlite3_extension_init=sqlite3_vec1_init"
zig cc -target x86_64-linux-gnu.2.28 $COMMON -DVEC1SIMD=SCALAR       -o vec1scalar.o vec1.c
zig cc -target x86_64-linux-gnu.2.28 $COMMON -DVEC1SIMD=AVX2 -mavx2 -mfma -o vec1avx2.o vec1.c
# arm64 platforms: one object, no VEC1SIMD, NEON is automatic
```

Why each unusual flag is there:

| Flag | Reason |
|---|---|
| `-DVEC1_STATIC` | Compiles against `sqlite3.h` directly, without the loadable-extension API |
| `-DVEC1SIMD=` | Upstream's two-object method for run-time AVX2 selection |
| `-D__STRICT_ANSI__` | **Needed.** Without it vec1's profiling timer executes `rdtscp` unconditionally, and the program dies with SIGILL on a CPU lacking it [ran: Nehalem, Westmere, core2duo and qemu64 models under QEMU, and SandyBridge with `-rdtscp`]. This should be reported upstream. It defines a reserved macro, so a small vendored patch may be cleaner |
| `-Dsqlite3_extension_init=sqlite3_vec1_init` | Upstream's entry point has the generic name every extension uses, so renaming it prevents future clashes |

**Registration (`poc/vec_poc.jai`).** It needs no change to the binding, because `C.auto_extension` is already bound:

```jai
sqlite3_vec1_init :: (db: *void, err: **u8, api: *void) -> s32 #c_call #foreign poc_lib;
C.auto_extension(cast(() -> void #c_call) sqlite3_vec1_init);
```

**Results.**

| Check | Result |
|---|---|
| `none` and `flat`, L2 and cosine: 2,000 × 64, 20 queries, top 10 | Ids and order match independent float64 distances in Jai, within 1e-4 relative [ran] |
| `vec1_l2_distance`, `vec1_cos_distance` | Match Jai [ran] |
| ANN, 20,000 × 128, held-out queries, reranked | Recall@10 of 1.0 at K=100 and K=300, 0.65 at K=10; all reranked distances match Jai [ran]. This data is easy, so don't read 1.0 as typical |
| Metadata filter | Matches filtered brute force [ran] |
| Delete inside a transaction, then rollback | The row vanishes and comes back [ran] |
| +Inf, or a wrong-length vector | Refused with a clear message [ran] |
| File database, close, reopen, query, `pragma integrity_check` | Pass [ran] |
| The committed options, including `SQLITE_DQS=0` and `SQLITE_ENABLE_API_ARMOR` | No conflict [ran] |
| The same program with the `vec1.c` from the 3.54.1 tag | Passes [ran] |
| **linux-arm64**, cross-compiled Jai under QEMU | All checks pass, `version 0.8 (NEON, multi-threaded)` [ran] |
| x64 CPUs without AVX2 (static musl C test under QEMU, Nehalem to Haswell models) | Correct answer after the `rdtscp` fix [ran] |

**Archive growth [ran].** These add the objects to the committed archive:

| Platform | Before | After | Growth |
|---|---:|---:|---:|
| linux-x64 | 2,045,182 | 2,437,656 | +392,474 (19.2%) |
| linux-arm64 | 2,038,862 | 2,202,884 | +164,022 (8.0%) |
| macos-arm64 | 2,015,936 | 2,166,272 | +150,336 (7.5%) |
| macos-x64 | 1,795,328 | 2,110,464 | +315,136 (17.6%) |
| windows-x64 | Not built here | Unknown | mingw objects total about 331 KB, not comparable to MSVC |

**Executable size [ran].** A SQLite program that doesn't register vec1 gained 4 KB and contains no vec1 symbols; I did not find out why it gained those bytes. A program that registers it grew by 187,544 bytes, to 2.44 MB. `ldd` still shows only libc and libm.

**What's unverified.**

| Platform | Status |
|---|---|
| linux-x64 | Run natively. AVX2 path used by the Jai PoC. The scalar path ran only in the C test under QEMU, because this host's glibc is itself `x86_64_v4`, so even a Jai hello world dies on those QEMU models |
| linux-arm64 | Run under QEMU, not on hardware |
| macos-arm64, macos-x64 | Compile and archive only. **Never linked or run** |
| windows-x64 | Both objects compile against mingw headers with zig. **MSVC never run.** A clang-cl attempt with mingw headers failed on the headers themselves, so it says nothing about vec1 |

## 6. API design

A prototype of the core is at `poc/api/sketch.jai`, compiled and run against the unmodified module [ran]. It covers enabling the extension, the `bind` overload, `column_vector`, `nearest` and the model flow. `bind_static`, `create_vector_table`, `train_vector_index`, `vector_recall` and the `blob` note option are design only.

```jai
#import "sqlite";
#import "sqlite/vector";        // Separate, so only programs that use it link vec1. Same layout as sqlite/orm.

vector_search_enable();         // Once, before the first open. Wraps C.auto_extension.

// sqlite/module.jai: new overloads beside the existing ones.
bind :: (s: Stmt, index: int, v: [] float32) -> Sqlite_Error;     // [N] float32 converts to this. Copies.
bind_static :: (s: Stmt, index: int, v: [] float32) -> Sqlite_Error;   // For bulk inserts.
column_vector :: (s: Stmt, index: int, out: [] float32) -> bool;  // Copies; false on a length mismatch.

// Typed tables and results.
Vector_Metric :: enum u8 { L2; COSINE; }
Vector_Index_Kind :: enum u8 { NONE; FLAT; }
Neighbor :: struct { rowid: s64; distance: float64; }

create_vector_table :: (db: Db, name: string, metric := Vector_Metric.COSINE, index := Vector_Index_Kind.FLAT, metadata: ..string) -> Sqlite_Error;

Nearest_Options :: struct {
    k := 10;
    nprobe: float64 = 0;     // 0 keeps vec1's default of 5% of buckets.
    oversample := 10;        // A trained table fetches k * oversample, then ranks by true distance.
    where_sql := "";         // Metadata filter. See the trap in section 4.
}
nearest :: (db: Db, table: string, query: [] float32, options := Nearest_Options.{}) -> [] Neighbor, Sqlite_Error;

Train_Options :: struct { buckets := 0; quantizer := "opq"; code_size := 64; threads := 1; sample := 0; }
train_vector_index :: (db: Db, table: string, options := Train_Options.{}) -> Sqlite_Error;
vector_recall :: (db: Db, table: string, queries: [] float32, options: Nearest_Options) -> float64, Sqlite_Error;
```

`vector_recall` is there because recall varies this much by dataset: it compares an ANN table against the exact answer for sample queries.

**Things found in the current binding [ran or read]:**

- `bind_all`, `exec` and `query_*` give `MISMATCH (cannot bind parameter 1 of type ARRAY)` for `[] float32`. `bind_any`'s array case needs a float32 branch.
- **`row_as` silently leaves a `[N] float32` member at zero**, because `read_column` skips it. It should copy the blob, checking the length. A wrong length should not pass silently.
- A blob pointer from SQLite carries no alignment promise, so don't return a borrowed `[] float32`. Copy, as `column_vector` does [inferred].
- Vectors are in machine byte order, and models work only between machines with the same float byte order [read]. All five targets are little-endian.

### Integration with the ORM

`docs/research/sqlite-orm.md`, section 7, proposes `Vector(N)` and leaves extensions to this report. Your example of `@vector(384)` on `[384] float32` works: Jacket keeps the note as the string `"vector(384)"`, and `type_info` exposes the array's count and element type [ran, `poc/api/notes.jai`]. A note with arguments and no spaces also arrives intact.

I suggest the plain array with a note. It needs no new type, it fits the ORM's note-driven design, and the note can state the index.

```jai
Doc :: struct @table(docs) {
    id: s64;                 @primary_key
    title: string;
    embedding: [384] float32;  @vector(384,cos)         // Companion vec1 table.
    summary: [384] float32;    @vector(384,cos,blob)    // Plain BLOB column; no vec1 table. Exact via vec1_cos_distance.
}
#run check_model(Doc);       // Rejects a dimension that disagrees with the array, or a non-float32 element.
```

The default stores the vector in a companion vec1 table named `<table>_<member>`, which shares the base table's rowid:

| Operation | Behaviour |
|---|---|
| Create | `create_table` also creates the companion and a delete trigger. Verified in the prototype, and under `PRAGMA trusted_schema=off` in `poc/ctl/shadow.c` [ran] |
| Insert, update | The ORM writes both tables in one transaction. Rollback covers both [ran] |
| Delete | The trigger removes the vector, and rollback restores it [ran] |
| Read | Join on rowid, copying the vector into the fixed array [ran] |
| Query | `nearest_models(db, Doc, .embedding, query, k) -> [] Scored(Doc)`. The prototype returned the expected row and distance, and vectors round-trip exactly [ran] |

What the ORM needs to know:

1. **Primary key:** the companion's rowid needs an integer key, so `check_model` should reject `@vector` on a model with a text or composite key unless it uses `blob`.
2. **Shadow tables:** vec1 creates `<name>_config`, `_base`, `_idx`, `_model` and `_meta` [ran]. The migration planner (S4) must ignore them and must not rebuild a virtual table.
3. **Training:** `vec1_train` is `SQLITE_DIRECTONLY` [read], so it can't run from a trigger or view. It stays an explicit call or a migration step, and is not part of `create_table`.
4. **Filters:** the note `@vector_filter` on a member could copy it into a vec1 metadata column. It adds duplication that must stay in sync, so leave it for later. The base-table join with streaming works without it [read].
5. **Compile-time SQL checking (S3):** statements using vec1 prepare only where vec1 is registered, so that build needs the same two objects and the same registration. This matches the ORM report's note about one source list.
6. **`vec_distance` stub:** the ORM's `#code vec_distance(...)` should map to `vec1_l2_distance` or `vec1_cos_distance`, chosen from the note.

## 7. Effort and risk

### Work for all five platforms

| Step | Estimate | Notes |
|---|---|---|
| Pin and fetch `vec1.c` | 1–2 hours | It isn't in the amalgamation zip (0 mentions in `sqlite3.c`). See decision 1 |
| `tools/build_libs.jai` | About 1 day | `compile_c` takes one flag list per call and names objects after the source, so two builds of one file collide. Use small wrappers (`vec1_scalar.c`, `vec1_avx2.c`) or different directories and names. `build_with_zig` assumes one object and must be rewritten. Keep `-O2` for `sqlite3.c` and `-O3` for vec1, whose build rules ask for it [read]. On MSVC add `/arch:AVX2` to one object only |
| Build and commit four archives, plus Windows | About 1 day, mostly CI | Windows has never produced a committed archive for this binding |
| `sqlite/vector` module and bind and column additions | 1–2 days | The prototype is most of it |
| Tests, including distances against independent values | About 1 day | Assert `vec1_info()` reports `AVX2` on capable x64 hosts, so a degraded dispatch fails visibly |
| README, options table, license note | 2–3 hours | |
| **Total** | **About 1 week** with CI working; Windows is the main unknown | |

ORM integration is separate and depends on that work's M1, M2 and S4.

### Risks to the existing binding and combined link

| Risk | Status |
|---|---|
| Breaking existing SQLite behaviour | **Low.** `sqlite3.o` is byte-identical. 49 of 49 binding tests pass with the merged archive [ran] |
| Combined link | **Low on linux-x64.** The all-bindings integration links and passes [ran]. No symbol clash with blake3, ffmpeg, sherpa-onnx, llvm-faust, faust or soloud [ran, linux-x64 archives only]. The untracked `chromaprint` and `audacity-timestretch` folders appeared during this work and were not checked |
| New link dependencies | `pthread_create` is already referenced by the committed archive [ran], so no change. **New: `__cpu_model` and `__cpu_indicator_init` on x64.** `cc` resolves them from libgcc [ran] |
| macOS x64 link | **Unverified risk.** Jacket runs Xcode's `ld` directly [read, guide]. The guide lists `libclang_rt.osx.a` as present, which should supply `___cpu_model` [inferred]. Test this first; if it fails, ship that platform scalar-only |
| Silent loss of AVX2 | **Seen once.** With zig's compiler-rt as the linker's runtime, dispatch reported Scalar on an AVX2 CPU, with correct but slower results [ran]. `gcc`, `clang` and the Jai `cc` path chose AVX2 [ran]. Covered by the test above |
| Experimental `ld.lld` consumer path in the guide | Would lack libgcc, so likely unresolved `__cpu_model` [inferred]. Only matters if that path ever ships |
| Windows `__declspec(dllexport)` on the entry point | Static objects with an export may make the linker emit `.lib` and `.exp` files beside the program [inferred]. Harmless but untidy; check in CI |
| ODR hazard between AVX2 and scalar objects | Checked: the AVX2 object exports only `sqlite3Vec1InitAVX2`, with no weak symbols [ran, Linux] |
| vec1 maturity | **The real risk.** See below |

**vec1 maturity, in detail.** It is 0.8 with no stated compatibility promise [read]. Between the 3.54.1 code and 2026-12-05 upstream fixed, among others, a use-after-free in `xFilter`, a buffer overread in OPQ training, unvalidated sizes when loading records and models, integer overflows, and transaction bugs such as a stale model cache after savepoint rollback [read, commit log]. The steady fixes are good for the long term, but they show young code. So:

- **Treat a database file containing vec1 tables as trusted input** until this settles. Several fixes concern corrupt models.
- **Keep the source vectors reproducible**, or expect to re-embed: an on-disk format change between 0.x versions is possible. It has a format version field [read], but I did not test an upgrade.
- **Keep the module separate**, so all of this touches only programs that opt in.
- **`vec1_train` with `nthread` uses native threads** [ran]. I did not test a Jai procedure as its `progress` callback, so don't assume that it is safe.

## 8. Decisions for you

1. **Which `vec1.c`?** The 3.54.1 tag matches the rest of the binding but lacks the fixes above. I recommend trunk at commit `2e92e83` (SHA-256 `2cf27a0d333f7b14d17e914f140943987f808bda9d93d788bf6f6dfe484349cf`, Fossil `f449e499a6afb62d4f819b2d95d02a02c8f0ecfee9e59926bffba2c5a59c908a`), which passed everything here against 3.54.1, vendored with its hash. The alternative is waiting for the next SQLite release. Trunk needs a re-pin on each SQLite upgrade.
2. **How big will the data be, and how much recall do you need?** Below about 100k vectors, the choice is easy and needs no ANN. If it is 100k–2M, read-mostly, and needs recall above 0.95, sqlite-vector deserves a second look, including its MSVC patch.
3. **Do you need int8 or bit vectors, dot product or partition keys?** If so, vec1 can't do them today, which points to the sqlite-vec fork or sqlite-vector.
4. **Accept a pre-1.0 dependency?** It's opt-in, but its format and API may change.
5. **Merged or separate archive?** I assumed one merged `libsqlite3.a`, per the repo rule. It costs 150–390 KB of archive for everyone, but nothing in programs that don't use it.
6. **Report the `rdtscp` issue upstream?** I have not contacted anyone. Worth doing, since a fix would remove the odd flag.

## 9. Gaps in this research

- MSVC and macOS were never built with their native tools, and nothing ran on either.
- I did not run vec1's own test suite or any fuzzing. ANN mode's insert, delete and rollback paths were not tested directly; those PoC checks used `flat`.
- A write-heavy workload on a trained index, and recall drift over time, were not measured.
- No competitor was tuned as carefully as vec1, and no competitor's build was tried on other platforms except from its docs. libSQL and vectorlite were assessed from their docs and repos only, and sqlite-vss from its README.
- The libSQL metrics row is inferred from its tests, and I didn't confirm the libSQL API against current docs.
- The single real dataset is one point. Benchmarks were one short run on one machine.
- Scratch rule: my files and `TMPDIR` stayed in the scratch folder, and my zig runs pointed their caches there. The tool harness itself kept background-job logs under `/tmp/claude-1000/`. `~/.cache/zig` changed during this session, while other agents were active; I did not establish the cause, and I left it alone. `/tmp/x` holds a `libchromaprint.a` that isn't from this work.

**Sources**, all read on 2026-12-05:

- vec1: [overview](https://sqlite.org/vec1.html), [manual](https://sqlite.org/vec1doc.html), [reference](https://sqlite.org/vec1ref.html), [benchmarks](https://sqlite.org/vec1bench.html), [forum thread](https://sqlite.org/forum/forumpost/9fea7e0fbb6ddd2f), and `ext/vec1` through the [sqlite/sqlite GitHub mirror](https://github.com/sqlite/sqlite/tree/master/ext/vec1)
- Other extensions, repos and `gh` metadata: [asg017/sqlite-vec](https://github.com/asg017/sqlite-vec), [vlasky/sqlite-vec](https://github.com/vlasky/sqlite-vec), [sqliteai/sqlite-vector](https://github.com/sqliteai/sqlite-vector), [tursodatabase/libsql](https://github.com/tursodatabase/libsql), [1yefuwang1/vectorlite](https://github.com/1yefuwang1/vectorlite), [asg017/sqlite-vss](https://github.com/asg017/sqlite-vss), [unum-cloud/USearch](https://github.com/unum-cloud/USearch)
- Test data: [ann-benchmarks](https://ann-benchmarks.com/) (nytimes-256-angular)

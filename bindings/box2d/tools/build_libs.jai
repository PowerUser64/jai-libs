// Builds the prebuilt archive for the host and writes it to lib/<platform>/. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
//
// This replaces Box2D's CMake build: the sources are named here and compiled with `compile_c`, so a C compiler is all
// that's needed.
//   Linux    cc and ar.
//   macOS    Xcode Command Line Tools.
//   Windows  A Visual Studio prompt (cl, lib), for C17.
//
// The flags follow Box2D's own CMake release build, which is what its determinism test is written against:
// - NDEBUG, so Box2D's internal assertions are compiled out. The Jai module checks ids and world state before each call
//   instead, and Box2D's own input checks stay in place (they log and return a null id).
// - No fused multiply-add (`-ffp-contract=off`; MSVC's /fp:precise doesn't contract), so x64 and arm64 round alike.
// - SIMD: SSE2 on x64 and NEON on arm64, which every CPU of those kinds has. contact_solver_w8.c alone is compiled for
//   AVX2, and Box2D only calls it after `cpuid` says the CPU has AVX2. Upstream guarantees both widths give bitwise
//   identical results, and tests/determinism.jai checks that.
// - Single precision, the default: BOX2D_DOUBLE_PRECISION would change the ABI of every position.
//
// To cross-build for Linux, put a `cc` and `ar` for the target first on PATH and name the target:
//   jaic tools/build_libs.jai -interp -- force target=linux-arm64
#load "../../../tools/build_common.jai";

VERSION :: "3.2.0";
URL :: "https://github.com/erincatto/box2d/archive/refs/tags/v3.2.0.tar.gz";
SHA256 :: "ffec747b27a2267016f8d0240d658c82d187fb2271fa0f69fcbe53fbc067180d";

// src/CMakeLists.txt's list, less contact_solver_w8.c, which gets its own flags.
SOURCES :: string.[
    "aabb.c", "arena_allocator.c", "bitset.c", "body.c", "broad_phase.c", "constraint_graph.c", "contact.c",
    "contact_solver.c", "contact_solver_w4.c", "core.c", "distance.c", "distance_joint.c", "dynamic_tree.c",
    "geometry.c", "hull.c", "id_pool.c", "island.c", "joint.c", "manifold.c", "math_functions.c", "motor_joint.c",
    "mover.c", "mover_joint.c", "parallel_for.c", "physics_world.c", "pogo_joint.c", "prismatic_joint.c",
    "recording.c", "replay.c", "revolute_joint.c", "scheduler.c", "sensor.c", "shape.c", "simd.c", "snapshot.c",
    "solver.c", "solver_set.c", "table.c", "timer.c", "types.c", "weld_joint.c", "wheel_joint.c",
];

HEADERS :: string.["base.h", "box2d.h", "collision.h", "config.h", "constants.h", "id.h", "math_functions.h", "math_types.h", "types.h"];

main :: () {
    set_working_directory(tprint("%..", #filepath));

    platform := host_platform();
    for get_command_line_arguments() if begins_with(it, "target=") platform = slice(it, 7, it.count - 7);
    windows := begins_with(platform, "windows");
    x64 := ends_with(platform, "x64");

    output := tprint("lib/%/%", platform, ifx windows then "box2d.lib" else "libbox2d.a");
    if file_exists(output) && !wants_force() {
        print("% exists, nothing to do\n", output);
        return;
    }

    work := ".build";
    source := tprint("%/box2d-%", work, VERSION);
    fetch_and_unpack(URL, SHA256, tprint("%/box2d-%.tar.gz", work, VERSION), work);

    // The headers the generator reads, and the license, pinned beside the archive.
    make_directory_if_it_does_not_exist("vendor/include/box2d", recursive = true);
    for HEADERS copy_file(tprint("%/include/box2d/%", source, it), tprint("vendor/include/box2d/%", it));
    make_directory_if_it_does_not_exist("vendor/licenses", recursive = true);
    copy_file(tprint("%/LICENSE", source), "vendor/licenses/box2d-LICENSE");

    flags: [..] string;
    if windows {
        for string.["/std:c17", "/DNDEBUG", "/fp:precise", "/W0"] array_add(*flags, it);
        array_add(*flags, tprint("/I%/include", source), tprint("/I%/src", source));
    } else {
        // gnu17: C17 with the extensions CMake's C_EXTENSIONS turns on.
        for string.["-std=gnu17", "-DNDEBUG", "-ffp-contract=off", "-w"] array_add(*flags, it);
        array_add(*flags, tprint("-I%/include", source), tprint("-I%/src", source));
    }

    sources: [..] string;
    for SOURCES array_add(*sources, tprint("%/src/%", source, it));

    objects_dir := tprint("%/obj-%", work, platform);
    objects: [..] string;
    array_add(*objects, ..compile_c(sources, objects_dir, flags));

    // The AVX2 solver. GCC and Clang switch it on with a pragma in the file itself; MSVC needs the flag. On arm64 the
    // file compiles to nothing, which is harmless.
    wide_flags: [..] string;
    array_add(*wide_flags, ..flags);
    if windows && x64 array_add(*wide_flags, "/arch:AVX2");
    array_add(*objects, ..compile_c(.[tprint("%/src/contact_solver_w8.c", source)], objects_dir, wide_flags));

    archive_objects(objects, output);
    // The official Jai compiler doesn't link the C compiler's own runtime library.
    if platform == "linux-x64" check_needs_no_libgcc(output);
    if !file_exists(output) die("% was not written", output);
    print("wrote %\n", output);
}

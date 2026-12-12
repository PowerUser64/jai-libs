// The plugin stage: libs/audio-plugin, from its modules to a CLAP, a VST3 and an LV2 plugin that a host loads. README.md, "The plugin
// stage", says what each line means. run_libs.jai #loads this, and runs it for the
// word audio-plugin: a process and a folder of its own, as for a library.

PLUGIN :: "audio-plugin";

// Each folder of libs/ that the plugin needs, its modules first checked alone, in an order where each needs only those before it.
PLUGIN_LIBRARIES :: string.["dsp", "font", "clap", "vst3", "lv2", "audio-plugin"];
PLUGIN_MODULES :: string.["dsp", "font", "clap/c", "clap", "vst3/c", "vst3", "lv2/c", "lv2", "audio-plugin", "audio-plugin/gui",
    "audio-plugin/clap", "audio-plugin/vst3", "audio-plugin/lv2", "audio-plugin/host", "audio-plugin/build"];

Plugin_Trial_Format :: struct {
    name: string;           // its folder in libraries/, and its tests' file
    format: string;         // Plugin_Format's name
    entry_points: [] string;
}
PLUGIN_FORMATS :: Plugin_Trial_Format.[
    .{"clap", "CLAP", .["clap_entry"]},
    .{"vst3", "VST3", .["GetPluginFactory", "ModuleEntry", "ModuleExit"]},
    .{"lv2",  "LV2",  .["lv2_descriptor", "lv2ui_descriptor"]},
];
// Jacket's form of clap_entry points at these, so there they're exported too.
PLUGIN_JACKET_EXPORTS :: string.["audio_plugin_clap_init", "audio_plugin_clap_deinit", "audio_plugin_clap_get_factory"];

try_the_plugin :: () {
    test_timeout_ms = 15_000;  // each takes far less than a second
    for PLUGIN_LIBRARIES {
        source := tprint("%libs/%", here, it);
        if !file_exists(source) { fail("%: libs/% isn't in the kit", PLUGIN, it); return; }
        make_stage(it, source);
    }
    trial := tprint("%/gain_trial", stage);
    make_folder(trial);
    make_folder(tprint("%/tests", trial));
    make_folder(tprint("%/libraries", trial));
    make_folder(tprint("%/plugins", trial));
    for files_in(tprint("%plugin/tests", here), ".jai") copy_file_to(tprint("%plugin/tests/%", here, it), tprint("%/tests/%", trial, it));
    copy_file_to(tprint("%plugin/signals.jai", here), tprint("%/signals.jai", trial));
    if testing_missing rename_imports(trial);

    // The example's struct without its last line, which exports it.
    example := read_entire_file(tprint("%/audio-plugin/examples/gain/gain.jai", stage));
    at := find(example, "#insert #run export_plugin(");
    if at < 0 { fail("%: the example has no export_plugin line any more", PLUGIN); return; }
    write_entire_file(tprint("%/gain_struct.jai", trial), cut(example, 0, at));

    for PLUGIN_MODULES {
        l: Library;
        l.name = it;
        check_module(*l, it, tprint("%/%/module.jai", stage, it));
    }

    run_plugin_tests("core");

    #if OS != .LINUX {
        info("%: the shared libraries are for Linux only in this kit", PLUGIN);
        return;
    }

    // One library for each format, built straight from the source, so that one format's failure hides no other's, and build_plugin's neither.
    built: [PLUGIN_FORMATS.count] bool;
    for PLUGIN_FORMATS built[it_index] = build_one_format(it, trial);
    run_plugin_tests("entry");

    // The same plugin as its author builds it.
    bundles := build_with_build_plugin(trial);
    if !bundles {
        info("%: the host's tests below use bundles that this kit put together from the libraries above", PLUGIN);
        for PLUGIN_FORMATS if built[it_index] bundle_by_hand(it.name, trial);
    }
    build_with_a_dot(trial);
    for PLUGIN_FORMATS {
        if bundles || built[it_index] run_plugin_tests(it.name);
        else skipped_step("% tests/%.jai: there's no library to load", PLUGIN, it.name);
    }
}

run_plugin_tests :: (file: string) {
    label := tprint("% tests/%.jai", PLUGIN, file);
    results, problem := run_test_file("gain_trial", file);
    if problem.count { fail("%: %", label, problem); return; }
    if !results.count { fail("%: compiled, but no tests were found in it", label); return; }
    for results {
        if it.outcome == .PASS      pass("%: %", label, it.name);
        else if it.outcome == .SKIP skipped_step("%: %: %", label, it.name, it.text);
        else                        fail("%: %: %", label, it.name, it.text);
    }
}

build_one_format :: (f: Plugin_Trial_Format, trial: string) -> bool {
    label := tprint("% library %", PLUGIN, f.name);
    source := tprint("%/only_%.jai", trial, f.name);
    write_entire_file(source, tprint("#load \"gain_struct.jai\";\n#insert #run export_plugin(Gain, .{formats = .[.%]});\n", f.format));
    dir := tprint("%/libraries/%", trial, f.name);
    make_folder(dir);
    built := compile(label, "", tprint("%run_libs.jai", here), "-output_path", work_folder(label), "-exe", "worker", "-", "worker-library", source, dir, "Gain");
    if !built.ok { fail("%: %", label, built.reason); return false; }
    if !contains(built.output, "@@lib library NONE") { save_messages(label, built.output); fail("%: the build stopped early", label); return false; }
    path := tprint("%/Gain.so", dir);
    if !file_exists(path) {
        fail("%: compiled and linked, but there's no Gain.so. There are: %", label, plain_names(files_in(dir, "")));
        return false;
    }
    missing, others, runtime, ok := compare_exports(path, f.entry_points);
    if !ok { fail("%: it isn't a library this kit can read", label); return false; }
    if missing.count { fail("%: built, but it doesn't export %", label, plain_names(missing)); return false; }
    pass("%: built, and it exports %", label, plain_names(f.entry_points));
    info("%: as the compiler links it, it also exports % names of its run-time support and % others", label, runtime, others);
    check_it_needs_no_main(label, "Gain.so", path);
    return true;
}

// The example's own build.jai, which calls build_plugin. On this compiler it passes the linker a list of what to export.
build_with_build_plugin :: (trial: string) -> bool {
    label := tprint("% build_plugin", PLUGIN);
    folder := tprint("%/audio-plugin/examples/gain", stage);
    worked, linking := run_the_build_script(label, folder, "Gain");
    if !worked {
        // If linking failed, was it for the list?
        if !linking return false;
        module := tprint("%/audio-plugin/build/module.jai", stage);
        text := read_entire_file(module);
        LINE :: "problem = limit_exports(intermediate, *link);";
        if !contains(text, LINE) return false;
        write_entire_file(module, with_replaced(text, LINE, ""));
        label = tprint("%, without a list of what to export", label);
        worked = run_the_build_script(label, folder, "Gain");
        if !worked return false;
    }

    all: [..] string;
    for PLUGIN_FORMATS array_add(*all, ..it.entry_points);
    binaries := string.["Gain.clap", "Gain.vst3/Contents/x86_64-linux/Gain.so", "Gain.lv2/Gain.so"];
    for binaries {
        missing, others, runtime, ok := compare_exports(tprint("%/%", folder, it), all);
        if !ok                          fail("%: % isn't a library this kit can read", label, it);
        else if missing.count           fail("%: % doesn't export %", label, it, plain_names(missing));
        else if others + runtime > 0    fail("%: % exports the entry points, and % names that it shouldn't", label, it, others + runtime);
        else                            pass("%: % exports the six entry points and nothing else", label, it);
    }
    check_it_needs_no_main(label, "Gain.clap", tprint("%/Gain.clap", folder));
    for string.["Gain.vst3/Contents/Resources/moduleinfo.json", "Gain.lv2/manifest.ttl", "Gain.lv2/Gain.ttl", "Gain-licenses/NotoSans-OFL.txt"]
        if !file_exists(tprint("%/%", folder, it)) fail("%: it wrote no %", label, it);
    copy_file_to(tprint("%/Gain.clap", folder), tprint("%/plugins/Gain.clap", trial));
    copy_folder(tprint("%/Gain.vst3", folder), tprint("%/plugins/Gain.vst3", trial));
    copy_folder(tprint("%/Gain.lv2", folder), tprint("%/plugins/Gain.lv2", trial));
    return true;
}

run_the_build_script :: (label: string, folder: string, name: string) -> ok: bool, linking_failed: bool {
    built := compile(label, "", tprint("%/build.jai", folder), "-import_dir", stage, "-output_path", work_folder(label), "-exe", "worker");
    if !built.ok { fail("%: %", label, built.reason); return false, begins(built.reason, "linking failed"); }
    for string.[".clap", ".vst3", ".lv2"] if !file_exists(tprint("%1/%2%3", folder, name, it)) {
        save_messages(label, built.output);
        fail("%1: it ran, and wrote no %2%3", label, name, it);
        return false, false;
    }
    pass("%1: wrote %2.clap, %2.vst3 and %2.lv2", label, name);
    return true, false;
}

// A name with a dot in it, which is where the library's ending might be taken to start. Who looks at the names: hosts, in the files' own
// text.
build_with_a_dot :: (trial: string) {
    label := tprint("% build_plugin, named \"Gain 1.0\"", PLUGIN);
    folder := tprint("%/dotted", trial);
    make_folder(folder);
    write_entire_file(tprint("%/dotted.jai", folder), "#load \"../gain_struct.jai\";\n#insert #run export_plugin(Gain, .{formats = .[.CLAP, .VST3, .LV2]});\n");
    write_entire_file(tprint("%/build.jai", folder), "#import \"audio-plugin/build\";\n#run build_plugin(.{source = \"dotted.jai\", name = \"Gain 1.0\"});\n");
    worked := run_the_build_script(label, folder, "Gain 1.0");
    if !worked return;
    wanted := string.[
        "Gain 1.0.vst3/Contents/Resources/moduleinfo.json", "\"Name\": \"Gain 1.0\"",
        "Gain 1.0.lv2/manifest.ttl",                        "<Gain%201.0.so>",
        "Gain 1.0.lv2/manifest.ttl",                        "<Gain%201.0.ttl>",
    ];
    for i: 0..wanted.count/2 - 1 {
        text := read_entire_file(tprint("%/%", folder, wanted[2*i]));
        if contains(text, wanted[2*i + 1]) pass("%: % says %", label, wanted[2*i], wanted[2*i + 1]);
        else                               fail("%: % doesn't say %", label, wanted[2*i], wanted[2*i + 1]);
    }
    for string.["Gain 1.0.vst3/Contents/x86_64-linux/Gain 1.0.so", "Gain 1.0.lv2/Gain 1.0.so", "Gain 1.0.lv2/Gain 1.0.ttl"]
        if !file_exists(tprint("%/%", folder, it)) fail("%: it wrote no %", label, it);
}

// The bundles from the one-format libraries, beside which the plugin's own compile left what goes with them.
bundle_by_hand :: (name: string, trial: string) {
    from := tprint("%/libraries/%", trial, name);
    to := tprint("%/plugins", trial);
    if name == {
        case "clap"; copy_file_to(tprint("%/Gain.so", from), tprint("%/Gain.clap", to));
        case "vst3";
            for string.["Gain.vst3", "Gain.vst3/Contents", "Gain.vst3/Contents/x86_64-linux", "Gain.vst3/Contents/Resources"] make_folder(tprint("%/%", to, it));
            copy_file_to(tprint("%/Gain.so", from), tprint("%/Gain.vst3/Contents/x86_64-linux/Gain.so", to));
            copy_file_to(tprint("%/moduleinfo.json", from), tprint("%/Gain.vst3/Contents/Resources/moduleinfo.json", to));
        case "lv2";
            make_folder(tprint("%/Gain.lv2", to));
            for string.["Gain.so", "manifest.ttl", "Gain.ttl"] copy_file_to(tprint("%/%", from, it), tprint("%/Gain.lv2/%", to, it));
    }
}

plain_names :: (names: [] string) -> string {
    if !names.count return "nothing";
    b: String_Builder;
    for names print_to_builder(*b, "%1%2", ifx it_index then ", " else "", it);
    return builder_to_string(*b);
}

// ---- What a shared library exports ----

// Which of `wanted` the library at `path` doesn't export, and how many names besides: those of Jai's run-time support, whose names are public, and
// the rest, whose names may not be.
compare_exports :: (path: string, wanted: [] string) -> missing: [] string, others: int, runtime: int, ok: bool {
    missing: [..] string;
    names, ok := exported_names(path);
    if !ok return missing, 0, 0, false;
    for wanted if !has(names, it) array_add(*missing, it);
    others, runtime := 0;
    for names {
        if has(wanted, it) continue;
        #if #exists(BUILD_OS) if has(PLUGIN_JACKET_EXPORTS, it) continue;
        if begins(it, "__jai_runtime_") runtime += 1; else others += 1;
    }
    return missing, others, runtime, true;
}

// A library linked with crt1.o, a program's start, asks whoever loads it for a `main`. The tests' programs have one that it can see, so
// they'd load such a library, and most hosts wouldn't.
check_it_needs_no_main :: (label: string, file: string, path: string) {
    needed, ok := exported_names(path, undefined = true);
    if !ok || !needed.count  fail("%: this kit can't read what % needs", label, file);
    else if has(needed, "main") fail("%: % needs a `main` from the program that loads it, so most hosts can't load it. The tests below can", label, file);
    else                        pass("%: % needs no `main` from its host", label, file);
}

// The symbols that an ELF library for x86-64 defines for others: the global and weak ones of .dynsym. Or those it needs.
exported_names :: (path: string, undefined := false) -> [..] string, ok: bool {
    names: [..] string;
    bytes, read := read_entire_file(path);
    if !read || bytes.count < 64 || !begins(bytes, "\x7fELF\x02\x01") return names, false;
    sections := number_at(bytes, 40, 8);
    entry_size := number_at(bytes, 58, 2);
    count := number_at(bytes, 60, 2);
    for 0..count-1 {
        section := sections + it * entry_size;
        if number_at(bytes, section + 4, 4) != 11 continue;     // SHT_DYNSYM
        symbols := number_at(bytes, section + 24, 8);
        size := number_at(bytes, section + 32, 8);
        strings := number_at(bytes, sections + number_at(bytes, section + 40, 4) * entry_size + 24, 8);
        for i: 1..size/24 - 1 {
            symbol := symbols + i * 24;
            binding := number_at(bytes, symbol + 4, 1) >> 4;
            visibility := number_at(bytes, symbol + 5, 1) & 3;
            if (binding != 1 && binding != 2) || (number_at(bytes, symbol + 6, 2) == 0) != undefined || (visibility != 0 && visibility != 3) continue;
            start := strings + number_at(bytes, symbol, 4);
            end := start;
            while end < bytes.count && bytes[end] != 0 end += 1;
            array_add(*names, cut(bytes, start, end - start));
        }
        return names, true;
    }
    return names, false;
}

// `size` bytes, the lowest first. 0 outside the text.
number_at :: (bytes: string, at: int, size: int) -> int {
    if at < 0 || at + size > bytes.count return 0;
    value := 0;
    for 0..size-1 value |= (cast(int) bytes[at + it]) << (8 * it);
    return value;
}

// ---- The worker: what a child compiler does ----

// Whether these words were for it.
plugin_worker :: (words: [] string) -> bool {
    if words.count != 4 || words[0] != "worker-library" return false;
    source, dir, name := words[1], words[2], words[3];
    w := compiler_create_workspace("trial library");
    options := get_build_options(w);
    options.output_type = .DYNAMIC_LIBRARY;
    options.output_path = dir;
    options.output_executable_name = name;
    #if #exists(BUILD_OS) && OS != .WINDOWS options.output_executable_name = tprint("%.so", name);     // as build_plugin does
    options.intermediate_path = tprint("%/objects", dir);
    make_folder(options.intermediate_path);
    set_optimization(*options, .OPTIMIZED);     // Jacket's unoptimized libraries don't link on Linux
    set_import_path(*options, stage);
    set_build_options(options, w);
    compiler_begin_intercept(w);
    add_build_file(source, w);
    print("%library %\n", WORKER, wait_for_result(w));
    compiler_end_intercept(w);
    return true;
}

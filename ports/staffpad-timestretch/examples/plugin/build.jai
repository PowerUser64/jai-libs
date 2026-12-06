// SPDX-License-Identifier: GPL-2.0-or-later
// Builds pitch_shift.jai into PitchShift.clap, PitchShift.vst3, the VST 2 file and on macOS PitchShift.component,
// beside this file, and copies the license terms that must go with them into PitchShift-licenses/. From the port's
// folder (ports/staffpad-timestretch):
//   jaic examples/plugin/build.jai -import_dir ../../libs
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "audio-plugin/build";

#run {
    if !build_plugin(.{source = "pitch_shift.jai", name = "PitchShift", import_dirs = .["../../.."]}) exit(1);
    here := #filepath;
    out := tprint("%PitchShift-licenses", here);
    make_directory_if_it_does_not_exist(out);
    for string.["../../LICENSE", "../../NOTICE", "NOTICE"] {
        name := ifx it == "NOTICE" then "NOTICE-plugin" else path_filename(it);
        if !copy_file(tprint("%1%2", here, it), tprint("%/%", out, name)) { print("build: couldn't copy %\n", it); exit(1); }
    }
    print("build: wrote %\n", out);
}

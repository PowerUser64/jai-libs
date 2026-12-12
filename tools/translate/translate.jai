// Translates Jai that Jacket accepts into Jai that the official compiler accepts too. See module.jai for how, and rules.jai for what.
//
//     jaic tools/translate/translate.jai - [options] <file or folder>...
//
// Relative paths are from where it was started, which PWD has to say: see the README.
//
// It prints what it would change and what it can't, and changes nothing unless told to:
//     -write            write the translated text back. Only to the files named and those in the folders named: links in them aren't followed
//     -output <folder>  leave the source alone and write a whole copy of the one folder named, with its .jai files translated, into this new
//                       folder, which can't be in the one named. It holds a report too: official_compatibility.txt. Until it's complete, it's called
//                       <folder>.translate-part
//     -report <file>    write the report there (see report.jai for its lines)
//     -quiet            print only the problems and the summary
//     -no_problems      don't print the problems one by one
//     -some_values      print also what both compilers take, and where they differ for some values, such as a NaN. There are many, and they don't change the exit code
//     -text_only        don't ask the compiler: faster, needs no archives, and leaves more undecided
//     -host_only        ask the compiler only about this system, not all of them
//     -large            compile more than 40 programs in this one process, and go on after 6 GB. Each takes up to 0.3 GB for each system, given back only at the end
//
// In a folder it skips what starts with `.`, folders named `target`, and the jacket submodule, as .github/official-forms/check.jai does.
// With -output those are left out of the copy too, except that what starts with `.` is copied unchanged if git could have it: not .git, .build or .cache.
//
// The compiler is asked only about the programs and modules where knowing more could change something. For
// code with much to translate that's many, so name a library or two at a time. What they import is found in this repository; for others, add
// `-import_dir` before the `-`. A binding's archive must be there for this system (`jaic build.jai -interp -- libs <binding>`).
//
// The exit code is 0 if nothing is left that the official compiler rejects or may reject, 1 if something is, 2 for a wrong command line, and 3
// if a file couldn't be read or written. A program that doesn't compile makes it 1, whatever else happens.

#import "Compiler";
#import "Basic";
#load "command.jai";

#run,stallable {
    set_build_options_dc(.{do_output = false});
    code := run_command_line(get_build_options().compile_time_command_line);
    if code exit(code);
}

// Writes tags into copies of the files that tools/test_files.py made, for that script to check with other programs.
// Maintainers only. It says how to run both:
//   tag_files <folder>
#import "Basic";
#import "File";
#import "File_Utilities";
#import "String";
#import "taglib";

main :: () {
    args := get_command_line_arguments();
    if args.count != 2 { print("usage: tag_files <folder>\n"); exit(2); }
    out := tprint("%/tagged", args[1]);
    make_directory_if_it_does_not_exist(out);
    count := 0;
    for path: file_list(args[1], recursive = false) {
        name := path_filename(path);
        if ends_with(name, ".shn") continue; // TagLib only reads these.
        for step: string.["long", "short", "none"] {
            copy := tprint("%/%-%", out, step, name);
            data, ok := read_entire_file(path);
            if !ok || !write_entire_file(copy, data) die("cannot copy", path);
            file, error := open_tag_file(copy);
            if error.kind die(error_text(error), name);
            if step == {
                case "long";
                    title := "Näw ☃🎵";
                    for 1..8 title = tprint("% %", title, title);
                    must(set_title(*file, title), name);
                    must(set_property(*file, "ARTIST", "Ann 曲", "Bo"), name);
                    must(set_property(*file, "ALBUM", "Älbum"), name);
                    picture: [70_000] u8;
                    for * picture it.* = cast,no_check(u8) (it_index * 7);
                    must(set_pictures(*file, .[.{data = picture, mime_type = "image/jpeg", description = "Frönt"}]), name);
                case "short";
                    must(set_pictures(*file, .[]), name);
                    must(set_properties(*file, .[.{"TITLE", .["S"]}]), name);
                case "none";
                    must(set_pictures(*file, .[]), name);
                    must(set_properties(*file, .[]), name);
            }
            must(save(*file), name);
            close(*file);
            count += 1;
        }
    }
    print("% files written into %\n", count, out);
}

die :: (what: string, name: string) { print("%: %\n", name, what); exit(1); }
must :: (error: Taglib_Error, name: string) { if error.kind die(error_text(error), name); }

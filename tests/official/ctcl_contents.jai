// Question: what does Build_Options.compile_time_command_line hold? Does it include the file name and the lone "-"?
// (Entry 4, "Difference, inferred".) run_all.jai compiles this as: <compiler> ctcl_contents.jai ... - alpha beta
// Jacket gives [alpha|beta]. Words are printed without any folders, so no local path appears.
#import "Basic";
#import "Compiler";

ID :: "ctcl_contents";

#run {
    words := get_build_options().compile_time_command_line;
    b: String_Builder;
    append(*b, "[");
    for words {
        if it_index > 0 append(*b, "|");
        append(*b, base_name(it));
    }
    append(*b, "]");
    print("INFO %: count=% %\n", ID, words.count, builder_to_string(*b));
}

base_name :: (s: string) -> string {
    i := s.count - 1;
    while i >= 0 {
        if s[i] == #char "/" || s[i] == #char "\\" break;
        i -= 1;
    }
    result: string;
    result.data = s.data + i + 1;
    result.count = s.count - i - 1;
    return result;
}

main :: () {}

// Question: what does get_command_line_arguments() return inside #run? (Entry 14, UNKNOWN; inferred to be the
// compiler's own arguments.) Jacket: an empty list. Folders are stripped, so no local path appears.
// run_all.jai compiles this with "- alpha beta" too, to see whether those words show up.
#import "Basic";

ID :: "ct_args_run";

#run {
    args := get_command_line_arguments();
    b: String_Builder;
    append(*b, "[");
    for args {
        if it_index > 0 append(*b, "|");
        append(*b, base_name(it));
    }
    append(*b, "]");
    print("INFO %: count=% %\n", ID, args.count, builder_to_string(*b));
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

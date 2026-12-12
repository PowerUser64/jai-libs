// Question: does a struct take a member with its type's own name, `CodeModel: CodeModel;`? C headers have them. llvm-faust gives the type a second name instead: the question member_of_an_alias.
#import "Basic";
CodeModel :: enum s32 { SMALL :: 3; LARGE :: 6; }
Options :: struct { level: s32; CodeModel: CodeModel; }
main :: () {
    o: Options;
    o.CodeModel = .LARGE;
    print("% member_named_as_its_type: % bytes (8 wanted), %\n", ifx size_of(Options) == 8 && o.CodeModel == .LARGE then "PASS" else "FAIL", size_of(Options), o.CodeModel);
}

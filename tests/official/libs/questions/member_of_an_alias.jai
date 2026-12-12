// Question: may a member have the name of a type, if its own type goes by a second name for that? llvm-faust writes `CodeModel_Type :: CodeModel;` and `CodeModel: CodeModel_Type;`.
#import "Basic";
CodeModel :: enum s32 { SMALL :: 3; LARGE :: 6; }
CodeModel_Type :: CodeModel;
Options :: struct { level: s32; CodeModel: CodeModel_Type; }
main :: () {
    o: Options;
    o.CodeModel = .LARGE;
    print("% member_of_an_alias: % bytes (8 wanted), %\n", ifx size_of(Options) == 8 && o.CodeModel == .LARGE then "PASS" else "FAIL", size_of(Options), o.CodeModel);
}

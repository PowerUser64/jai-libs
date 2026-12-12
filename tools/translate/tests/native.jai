// Results of fixtures as native code: what is right in #run may not be there.
#import "Extensions/Testing";

an_ifx_at_the_limits_of_its_type :: (t: *Test) {
    expect(limits_are_right());
} @test

#scope_file
#import "Basic";
#import "String";
#import "File";

result_of :: (name: string) -> string {
    text, ok := read_entire_file(tprint("%fixtures/%.txt", #filepath, name));
    assert(ok, "no fixture %", name);
    _, _, after := split_from_left(text, "---- after ----\n");
    return replace(after, "main :: () { }", "");
}

#insert #run result_of("ifx_limits");

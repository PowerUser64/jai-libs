// test: compile_fail("field inner has @Param fields inside it")
// @Param fields in a struct field with no note.
#import "audio-plugin";
Inner :: struct { level: float; @Param }
Bad :: struct {
    INFO :: Plugin_Info.{id = "org.jai-libs.test.bad", name = "Bad", vendor = "jai-libs"};
    inner: [2] Inner;
    process :: (b: *Bad, block: *Process_Block) {}
}
#run export_plugin(Bad);
main :: () {}

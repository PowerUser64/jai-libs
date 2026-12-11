DIR :: "/projects/jai-bindings/.scratch/build-inproc/repo/tests/official/.out/exit_print";
#import "Basic";
#import "File";
#import "Process";
mark :: (stage: string) { write_entire_file(tprint("%/%.txt", DIR, stage), "reached"); }
#run {
    mark("started");
    print("@@probe line 1\n");
    mark("ended");
    exit(7);
}
main :: () {}

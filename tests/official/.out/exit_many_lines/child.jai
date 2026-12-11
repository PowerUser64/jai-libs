DIR :: "/projects/jai-bindings/.scratch/build-inproc/repo/tests/official/.out/exit_many_lines";
#import "Basic";
#import "File";
#import "Process";
mark :: (stage: string) { write_entire_file(tprint("%/%.txt", DIR, stage), "reached"); }
#run {
    mark("started");
    for 1..5000 print("@@probe line %\n", it);
    mark("ended");
    exit(7);
}
main :: () {}

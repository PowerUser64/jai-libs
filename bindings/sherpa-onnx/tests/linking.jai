// Where this binding's ONNX Runtime comes from. On Linux and macOS it's a private copy inside the archive, and
// bindings/onnxruntime's tools/check_with_sherpa.jai checks that the two copies are separate. On Windows the archive
// leaves ONNX Runtime out and programs link bindings/onnxruntime's (see c/link.jai), which is checked here. Elsewhere
// this file has no tests.
#import "Basic";
#import "File";
#import "String";
#import "Extensions/Testing";
#import "sherpa-onnx";

#if OS == .WINDOWS {
    Ort :: #import "onnxruntime";

    #load "../tools/coff_archive.jai";

    // The archive defines no ONNX Runtime symbol at all, so the linker can't take any of it from here, while the
    // onnxruntime binding's archive defines its C entry point and its C++ code.
    archive_leaves_onnxruntime_out :: (t: *Test) {
        ours, error := coff_archive_symbols(tprint("%../lib/windows-x64/sherpa-onnx.lib", #filepath));
        require(error == "", error);
        expect(array_find(ours, "SherpaOnnxCreateOfflineRecognizer"), "sherpa-onnx's archive lacks its own C API");
        onnxruntime_names := 0;
        for ours if is_onnxruntime_symbol(it) {
            if onnxruntime_names < 5 print("sherpa-onnx's archive defines %\n", it);
            onnxruntime_names += 1;
        }
        expect_equal(onnxruntime_names, 0);

        theirs, their_error := coff_archive_symbols(tprint("%../../onnxruntime/lib/windows-x64/onnxruntime.lib", #filepath));
        require(their_error == "", their_error);
        expect(array_find(theirs, "OrtGetApiBase"), "the onnxruntime binding's archive doesn't define OrtGetApiBase");
        expect(array_find(theirs, "OrtJaiGetApiBase"), "the onnxruntime binding's archive doesn't define OrtJaiGetApiBase");
        theirs_onnxruntime := 0;
        for theirs if is_onnxruntime_symbol(it) theirs_onnxruntime += 1;
        // 122,579 in 1.28.2; a few thousand would mean the archive isn't ONNX Runtime, or the name test is wrong.
        expect(theirs_onnxruntime > 50000, tprint("only % ONNX Runtime symbols in the onnxruntime binding's archive", theirs_onnxruntime));
    } @test

    // The ONNX Runtime sherpa-onnx reports is the onnxruntime binding's. With the archive above defining none of ONNX
    // Runtime, every sherpa-onnx test that runs a model here is running on that binding's copy. (The version text's
    // address can't tell copies apart: linkers merge identical string constants.)
    reports_the_onnxruntime_bindings_version :: (t: *Test) {
        expect_equal(sherpa_onnxruntime_version(), Ort.onnxruntime_version());
    } @test
}

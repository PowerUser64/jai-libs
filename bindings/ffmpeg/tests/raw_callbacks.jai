// A filter graph's `execute` callback, through the raw module, with no cast. C's `avfilter_execute_func*` is a function pointer, which is an
// `avfilter_execute_func` here, and so is the `avfilter_action_func` it's given to run. Until 9.1-3 the raw module had a pointer to each.
#import "Basic";
#import "Extensions/Testing";
Raw :: #import "ffmpeg/c";

Raw_Jobs :: struct { batches, jobs: int; }

// Runs the jobs one after another, on the calling thread.
raw_execute :: (ctx: *Raw.AVFilterContext, func: Raw.avfilter_action_func, arg: *void, ret: *s32, nb_jobs: s32) -> s32 #c_call {
    seen := cast(*Raw_Jobs) ctx.graph.opaque;
    seen.batches += 1;
    for 0..nb_jobs - 1 {
        result := func(ctx, arg, it, nb_jobs);
        if ret ret[it] = result;
        seen.jobs += 1;
    }
    return 0;
}

a_filter_runs_its_jobs_through_execute :: (t: *Test) {
    WIDTH :: 64;
    HEIGHT :: 32;
    seen: Raw_Jobs;
    graph := Raw.avfilter_graph_alloc();
    defer Raw.avfilter_graph_free(*graph);
    execute: Raw.avfilter_execute_func = raw_execute;
    graph.opaque = *seen;
    graph.execute = execute;
    graph.nb_threads = 4;

    source, flip, sink: *Raw.AVFilterContext;
    expect(Raw.avfilter_graph_create_filter(*source, Raw.avfilter_get_by_name("buffer"), "in", "video_size=64x32:pix_fmt=gray:time_base=1/25", null, graph) >= 0);
    expect(Raw.avfilter_graph_create_filter(*flip, Raw.avfilter_get_by_name("hflip"), "flip", null, null, graph) >= 0);
    expect(Raw.avfilter_graph_create_filter(*sink, Raw.avfilter_get_by_name("buffersink"), "out", null, null, graph) >= 0);
    expect_equal(Raw.avfilter_link(source, 0, flip, 0), 0);
    expect_equal(Raw.avfilter_link(flip, 0, sink, 0), 0);
    require(Raw.avfilter_graph_config(graph, null) >= 0);

    frame := Raw.av_frame_alloc();
    defer Raw.av_frame_free(*frame);
    frame.width = WIDTH;
    frame.height = HEIGHT;
    frame.format = xx Raw.AVPixelFormat.AV_PIX_FMT_GRAY8;
    require(Raw.av_frame_get_buffer(frame, 0) >= 0);
    for y: 0..HEIGHT - 1 for x: 0..WIDTH - 1 frame.data[0][y * frame.linesize[0] + x] = xx (x + y);
    require(Raw.av_buffersrc_write_frame(source, frame) >= 0);
    output := Raw.av_frame_alloc();
    defer Raw.av_frame_free(*output);
    require(Raw.av_buffersink_get_frame(sink, output) >= 0);

    expect(seen.batches > 0);
    expect(seen.jobs > seen.batches, "the work is split into several jobs");
    wrong := 0;
    for y: 0..HEIGHT - 1 for x: 0..WIDTH - 1 if output.data[0][y * output.linesize[0] + x] != WIDTH - 1 - x + y wrong += 1;
    expect_equal(wrong, 0);
} @test

// The raw module has AVFilterGraph twice, once inside AVFilterContext, which is what FFmpeg's calls are declared with. The test above uses that one.
#assert type_of(Raw.AVFilterGraph.execute) == Raw.avfilter_execute_func;
#assert type_of(Raw.AVFilterContext.AVFilterGraph.execute) == Raw.avfilter_execute_func;

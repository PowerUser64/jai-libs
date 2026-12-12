// Builds the prebuilt archive for the host and writes it to lib/<platform>/. Maintainers and CI only:
//   jaic tools/build_libs.jai -interp            does nothing if the archive exists
//   jaic tools/build_libs.jai -interp -- force   rebuilds
//
// This replaces SoLoud's GENie build: the sources are named here and compiled with `compile_c`, so nothing but a C and
// C++ compiler is needed. No CMake, GENie, make or audio development package.
//   Linux    cc (with C++ support), ld, objcopy, nm, ar. Backends: miniaudio, which dlopens ALSA, PulseAudio or JACK at
//            run time, and the null driver.
//   macOS    Xcode Command Line Tools. Backends: CoreAudio (AudioToolbox) and the null driver.
//   Windows  A Visual Studio prompt (cl, lib). Backends: WASAPI, WinMM and the null driver.
//
// On Linux and macOS, everything is merged into one relocatable object in which only the C API stays global. The
// bundled dr_wav, stb_vorbis and miniaudio, and the small C++ runtime in tools/soloud_shim.cpp, are then invisible to
// the rest of the program. COFF has no such step, so on Windows the archive is plain objects over the /MD CRT.
//
// Changes to upstream: `fixed_core_3d`, `fixed_core`, `fixed_audio_source` and `fixed_wav_stream` write changed copies of
// four of its files, which are compiled instead.
// Upstream's documentation says what its 3D audio should do: docsrc/concepts3d.mmd gives OpenAL's formulas.
//   Distance gain. `update3dVoices_internal` put it into each channel's volume and into the voice's, and the mixer multiplies
//     the two, so a source at a tenth of the volume played at a hundredth. The channels now hold only the panning.
//   Distance gain of 0 / 0. With LINEAR and equal limits, or a minimum of 0 and the source at the listener's own place, the
//     gain was NaN, and the clipper makes full level of that. It's 1 now: there's no distance to fade over.
//   Doppler. `doppler` is given the vector from the listener to the source, but its formula is for the one from the source to
//     the listener, so a source that came nearer sounded lower. Both speeds are negated. What it did at the speed of sound
//     and above is written anew too: with the source and the listener both that fast, in the same direction, it gave 0 / 0,
//     and the mixer crashed. Negating alone would only have moved that to the opposite direction. Such a voice is now silent.
//   Distance delay. `play3dClocked` measured it from the origin. It's from the listener now, as in `play3d`.
//   Voices at no speed, or too fast. `mixBus_internal` plays nothing of a voice whose step through its samples is 0, but it
//     mixed what the buffer still held, so the voice before it was heard twice, and uninitialized memory if there was none.
//     It's cleared now. A step of more than a block, 512 samples, never got on, so the mixer went on forever. Upstream's
//     limit is 4096, and lets NaN through. Such a voice is silent now.
//   Seeking. `AudioSourceInstance::seek` counted samples at the rate that the play speed gives, so at any speed but 1 it went to
//     the wrong place. It goes by the sound's own rate now. And any number is a time: below 0 and NaN are the start, and past
//     the end is the end. At speed 1, it goes where it went.
//   Loop points. Going back to one was a `seek` too, and three more things were wrong: it read what's before the loop point into
//     the buffer that the mixer was writing the output to, rounded down, so that frame 15 at 44100 Hz became 14, and took the
//     position that is heard for the one that is read. `seek_to_loop_point` goes around them. A loop of a whole sound does just
//     what it did.
//   Streams. WAV, FLAC and MP3 streams can be looped and sought, each with its decoder's own way, and an Ogg stream goes to the
//     frame, where it went to the packet after it.
//   Looping. The loop for inaudible voices that keep their place went on forever if there was nothing to play after the loop
//     point. It stops now, as the one for audible voices does.
//   Many voices. With more voices that must tick than can be active, and buses are such voices, `calcActiveVoices_internal`
//     gave them no buffers, and the mixer crashed. `mapResampleBuffers_internal` had room for 256 active voices, where
//     setMaxActiveVoiceCount takes up to 1023.
//   NaN and infinity. Whatever they come from, they played at full level. In `panAndExpand`, a voice whose volume is one is
//     silent, and the others go on. A sample that is one becomes 0 before each filter, as a filter that keeps it would be
//     silent for good, after each filter, and before the clipper. So do the global volume and the post-clip scaler.
//
// To cross-build for Linux, put a `cc` and `ar` for the target first on PATH, name the target and its other tools:
//   jaic tools/build_libs.jai -interp -- force target=linux-arm64 ld=ld.lld objcopy=llvm-objcopy nm=llvm-nm
#load "../../../tools/build_common.jai";

COMMIT :: "e82fd32c1f62183922f08c14c814a02b58db1873";
URL    :: "https://github.com/jarikomppa/soloud/archive/e82fd32c1f62183922f08c14c814a02b58db1873.tar.gz";
SHA256 :: "863c5a2501ac935fb88bb357b1375e50d75876dd1f37806f4045143f46dbf3f1";

CPP_SOURCES :: string.[
    // And core/soloud.cpp, core/soloud_core_3d.cpp and core/soloud_audiosource.cpp, changed: see fixed_core and those after it.
    "core/soloud_bus.cpp",
    "core/soloud_core_basicops.cpp", "core/soloud_core_faderops.cpp", "core/soloud_core_filterops.cpp",
    "core/soloud_core_getters.cpp", "core/soloud_core_setters.cpp", "core/soloud_core_voicegroup.cpp",
    "core/soloud_core_voiceops.cpp", "core/soloud_fader.cpp", "core/soloud_fft.cpp", "core/soloud_fft_lut.cpp",
    "core/soloud_file.cpp", "core/soloud_filter.cpp", "core/soloud_misc.cpp", "core/soloud_queue.cpp",
    "core/soloud_thread.cpp",

    "filter/soloud_bassboostfilter.cpp", "filter/soloud_biquadresonantfilter.cpp", "filter/soloud_dcremovalfilter.cpp",
    "filter/soloud_duckfilter.cpp", "filter/soloud_echofilter.cpp", "filter/soloud_eqfilter.cpp",
    "filter/soloud_fftfilter.cpp", "filter/soloud_flangerfilter.cpp", "filter/soloud_freeverbfilter.cpp",
    "filter/soloud_lofifilter.cpp", "filter/soloud_robotizefilter.cpp", "filter/soloud_waveshaperfilter.cpp",

    "audiosource/ay/chipplayer.cpp", "audiosource/ay/sndbuffer.cpp", "audiosource/ay/sndchip.cpp",
    "audiosource/ay/sndrender.cpp", "audiosource/ay/soloud_ay.cpp",
    "audiosource/monotone/soloud_monotone.cpp",
    "audiosource/noise/soloud_noise.cpp",
    "audiosource/sfxr/soloud_sfxr.cpp",
    "audiosource/speech/darray.cpp", "audiosource/speech/klatt.cpp", "audiosource/speech/resonator.cpp",
    "audiosource/speech/soloud_speech.cpp", "audiosource/speech/tts.cpp",
    "audiosource/tedsid/sid.cpp", "audiosource/tedsid/soloud_tedsid.cpp", "audiosource/tedsid/ted.cpp",
    "audiosource/vic/soloud_vic.cpp",
    "audiosource/vizsn/soloud_vizsn.cpp",
    "audiosource/wav/dr_impl.cpp", "audiosource/wav/soloud_wav.cpp", // and soloud_wavstream.cpp, from fixed_wav_stream

    "backend/null/soloud_null.cpp",
];

C_SOURCES :: string.["audiosource/wav/stb_vorbis.c"];

SHIM_EXPORTS :: string.[
    "soloud_shim_engine_created", "soloud_shim_engine_destroyed", "soloud_shim_source_destroy",
    "soloud_shim_source_engine", "soloud_shim_DuckFilter_create", "soloud_shim_DuckFilter_setParams",
    "soloud_shim_EqFilter_create", "soloud_shim_EqFilter_setParam",
];

main :: () {
    root := tprint("%..", #filepath);
    set_working_directory(root);

    platform := host_platform();
    if option("target") platform = option("target");
    windows := begins_with(platform, "windows");
    macos := begins_with(platform, "macos");

    output := tprint("lib/%/%", platform, ifx windows then "soloud.lib" else "libsoloud.a");
    if file_exists(output) && !wants_force() { print("% exists, nothing to do\n", output); return; }

    work := ".build";
    source := tprint("%/soloud-%", work, COMMIT);
    fetch_and_unpack(URL, SHA256, tprint("%/soloud-%.tar.gz", work, COMMIT), work);
    make_directory_if_it_does_not_exist("vendor/include", recursive = true);
    copy_file(tprint("%/include/soloud_c.h", source), "vendor/include/soloud_c.h");

    cpp: [..] string;
    for CPP_SOURCES array_add(*cpp, tprint("%/src/%", source, it));
    array_add(*cpp, fixed_core(source));
    array_add(*cpp, fixed_core_3d(source));
    array_add(*cpp, fixed_audio_source(source));
    array_add(*cpp, fixed_wav_stream(source));
    array_add(*cpp, c_api_without_openmpt(source));
    array_add(*cpp, "tools/soloud_shim.cpp");

    flags: [..] string;
    if windows {
        for string.["/DNDEBUG", "/DSOLOUD_NO_ASSERTS", "/D_CRT_SECURE_NO_WARNINGS", "/DWITH_NULL", "/DWITH_WASAPI", "/DWITH_WINMM"]
            array_add(*flags, it);
        array_add(*flags, tprint("/I%/include", source));
        array_add(*cpp, tprint("%/src/backend/wasapi/soloud_wasapi.cpp", source));
        array_add(*cpp, tprint("%/src/backend/winmm/soloud_winmm.cpp", source));
    } else {
        for string.["-DNDEBUG", "-DSOLOUD_NO_ASSERTS", "-DWITH_NULL"] array_add(*flags, it);
        array_add(*flags, tprint("-I%/include", source));
        if macos {
            array_add(*flags, "-DWITH_COREAUDIO");
            array_add(*cpp, tprint("%/src/backend/coreaudio/soloud_coreaudio.cpp", source));
        } else {
            // miniaudio dlopens ALSA, PulseAudio and JACK at run time by default, so it needs none of their headers.
            for string.["-DWITH_MINIAUDIO", "-DMA_NO_ENCODING", "-DMA_NO_GENERATION"] array_add(*flags, it);
            array_add(*cpp, tprint("%/src/backend/miniaudio/soloud_miniaudio.cpp", source));
        }
    }

    cpp_flags: [..] string;
    array_add(*cpp_flags, ..flags);
    if windows {
        for string.["/EHs-c-", "/GR-", "/D_HAS_EXCEPTIONS=0"] array_add(*cpp_flags, it);
    } else {
        for string.["-std=c++11", "-fno-exceptions", "-fno-rtti", "-fno-threadsafe-statics"] array_add(*cpp_flags, it);
    }

    c: [..] string;
    for C_SOURCES array_add(*c, tprint("%/src/%", source, it));

    objects_dir := tprint("%/obj-%", work, platform);
    objects: [..] string;
    array_add(*objects, ..compile_c(cpp, objects_dir, cpp_flags));
    array_add(*objects, ..compile_c(c, objects_dir, flags));

    if windows {
        archive_objects(objects, output);
    } else {
        api := public_symbols("vendor/include/soloud_c.h");
        keep := tprint("%/keep-%.txt", work, platform);
        builder: String_Builder;
        for api print_to_builder(*builder, "%\n", ifx macos then tprint("_%", it) else it);
        write_entire_file(keep, builder_to_string(*builder));
        print("% public symbols\n", api.count);
        merged := tprint("%/soloud-%.o", work, platform);
        if macos merge_macos(objects, keep, merged);
        else merge_linux(objects, keep, merged, api, work, platform);
        archive_objects(.[merged], output);
    }

    if !file_exists(output) die("% was not written", output);
    print("wrote %\n", output);
}

// `name=value` from the command line, or "".
option :: (name: string) -> string {
    prefix := tprint("%=", name);
    for get_command_line_arguments() if begins_with(it, prefix) return slice(it, prefix.count, it.count - prefix.count);
    return "";
}

option_or :: (name: string, fallback: string) -> string {
    value := option(name);
    return ifx value then value else fallback;
}

// Upstream's soloud_c.cpp defines every Openmpt_ function and so needs libopenmpt's wrapper. This writes a copy next to
// it without them: each is a signature line, then a body that ends with `}` in column one.
c_api_without_openmpt :: (source: string) -> string {
    text, ok := read_entire_file(tprint("%/src/c_api/soloud_c.cpp", source));
    if !ok die("cannot read soloud_c.cpp");
    out: String_Builder;
    skipping := false;
    removed := 0;
    for line: split(text, "\n") {
        if skipping {
            if begins_with(line, "}") skipping = false;
            continue;
        }
        if contains(line, "Openmpt_") {
            skipping = true;
            removed += 1;
            continue;
        }
        append(*out, line);
        append(*out, "\n");
    }
    result := builder_to_string(*out);
    if !removed || contains(result, "Openmpt_") die("soloud_c.cpp does not have the expected Openmpt_ functions");
    print("removed % Openmpt functions from soloud_c.cpp\n", removed);
    path := tprint("%/src/c_api/soloud_c_no_openmpt.cpp", source);
    if !write_entire_file(path, result) die("cannot write %", path);
    return path;
}

Change :: struct { before, after: string; }

// src/core/soloud_core_3d.cpp with the changes to 3D audio that are described at the top of this file.
fixed_core_3d :: (source: string) -> string {
    DOPPLER :: #string END
		float vls = aDeltaPos.dot(aDstVel) / deltamag;
		float vss = aDeltaPos.dot(aSrcVel) / deltamag;
		float maxspeed = aSoundSpeed / aFactor;
		vss = MIN(vss, maxspeed);
		vls = MIN(vls, maxspeed);
END;
    DOPPLER_FIXED :: #string END
		// jai-libs: aDeltaPos goes from the listener to the source, and the formula is for the other way, so both are negated.
		float vls = -aDeltaPos.dot(aDstVel) / deltamag;
		float vss = -aDeltaPos.dot(aSrcVel) / deltamag;
		// jai-libs: in place of limiting them to the speed of sound, which gave x / 0 and 0 / 0. Nothing is heard at 0.
		if (!(aFactor * vls < aSoundSpeed) || !(aFactor * vss < aSoundSpeed))
			return 0.0f;
END;

    GAIN :: "				v->mChannelVolume[j] = vol * speakervol;\n";
    GAIN_FIXED :: "				v->mChannelVolume[j] = speakervol; // jai-libs: not times vol, which is in m3dVolume, and the mixer multiplies both\n";

    INVERSE :: "		return aMinDistance / (aMinDistance + aRolloffFactor * (distance - aMinDistance));\n";
    INVERSE_FIXED :: #string END
		float denominator = aMinDistance + aRolloffFactor * (distance - aMinDistance);
		if (denominator == 0) // jai-libs: 0 / 0 with a minimum of 0, at the listener's place
			return 1;
		return aMinDistance / denominator;
END;
    LINEAR :: "		return 1 - aRolloffFactor * (distance - aMinDistance) / (aMaxDistance - aMinDistance);\n";
    LINEAR_FIXED :: #string END
		if (aMaxDistance == aMinDistance) // jai-libs: 0 / 0
			return 1;
		return 1 - aRolloffFactor * (distance - aMinDistance) / (aMaxDistance - aMinDistance);
END;
    EXPONENTIAL :: "		return (float)pow(distance / aMinDistance, -aRolloffFactor);\n";
    EXPONENTIAL_FIXED :: #string END
		if (distance == aMinDistance) // jai-libs: 0 / 0 with a minimum of 0, at the listener's place
			return 1;
		return (float)pow(distance / aMinDistance, -aRolloffFactor);
END;

    // Only play3dClocked has this without taking the listener's place away first.
    DELAY :: #string END
		if (aSound.mFlags & AudioSource::DISTANCE_DELAY)
		{
			float dist = pos.mag();
END;
    DELAY_FIXED :: #string END
		if (aSound.mFlags & AudioSource::DISTANCE_DELAY)
		{
			if (!(aSound.mFlags & AudioSource::LISTENER_RELATIVE)) // jai-libs: from the listener, as in play3d
			{
				pos.mX -= m3dPosition[0];
				pos.mY -= m3dPosition[1];
				pos.mZ -= m3dPosition[2];
			}
			float dist = pos.mag();
END;
    changes := Change.[
        .{ DOPPLER, DOPPLER_FIXED },
        .{ GAIN, GAIN_FIXED },
        .{ INVERSE, INVERSE_FIXED },
        .{ LINEAR, LINEAR_FIXED },
        .{ EXPONENTIAL, EXPONENTIAL_FIXED },
        .{ DELAY, DELAY_FIXED },
    ];
    return changed_copy(source, "core/soloud_core_3d", changes);
}

// src/core/soloud.cpp, which holds the mixer, with NaN and infinity kept out of the output.
fixed_core :: (source: string) -> string {
    FINITE :: "	void panAndExpand(AudioSourceInstance *aVoice,";
    FINITE_FIXED :: #string END
	// jai-libs: 0 in place of NaN and infinity.
	static float finite_or_zero(float aValue)
	{
		return (aValue >= -FLT_MAX && aValue <= FLT_MAX) ? aValue : 0.0f;
	}

	static void make_finite(float *aBuffer, unsigned int aCount)
	{
		for (unsigned int i = 0; i < aCount; i++)
			aBuffer[i] = finite_or_zero(aBuffer[i]);
	}

	// jai-libs: back to where a looping voice starts again. See the top of build_libs.jai.
	static result seek_to_loop_point(AudioSourceInstance *aVoice)
	{
		float scratch[SAMPLE_GRANULARITY * MAX_CHANNELS]; // not the mixer's, which holds output
		const unsigned int size = SAMPLE_GRANULARITY * MAX_CHANNELS;
		if (!(aVoice->mLoopPoint > 0)) // and NaN
			return aVoice->seek(0, scratch, size);

		const double frame = floor(aVoice->mLoopPoint * aVoice->mBaseSamplerate + 0.5);
		if (!(frame < 0x7fffff00)) // no such place
			return INVALID_PARAMETER;

		// seek() rounds down, so half a frame more is exact. From its own place it goes to the start first, and counts from there.
		const double seconds = (frame + 0.5) / aVoice->mBaseSamplerate;
		const double position = aVoice->mStreamPosition;
		aVoice->mStreamPosition = seconds;
		const result res = aVoice->seek(seconds, scratch, size);
		aVoice->mStreamPosition = res == SO_NO_ERROR ? aVoice->mLoopPoint : position;
		return res;
	}

	void panAndExpand(AudioSourceInstance *aVoice,
END;
    VOICE :: #string END
			pan[k] = aVoice->mCurrentChannelVolume[k];
			pand[k] = aVoice->mChannelVolume[k] * aVoice->mOverallVolume;
END;
    VOICE_FIXED :: #string END
			// jai-libs: finite_or_zero. The volume is written back, as mono output reads it again.
			aVoice->mCurrentChannelVolume[k] = finite_or_zero(aVoice->mCurrentChannelVolume[k]);
			pan[k] = aVoice->mCurrentChannelVolume[k];
			pand[k] = finite_or_zero(aVoice->mChannelVolume[k] * aVoice->mOverallVolume);
END;
    STEP :: #string END
				if (step > (1 << (32 - FIXPOINT_FRAC_BITS)))
					step = 0;
END;
    STEP_FIXED :: #string END
				if (!(step >= 0 && step <= SAMPLE_GRANULARITY)) // jai-libs: with more than a block to a step, this never ends. Catches NaN too
					step = 0;
END;
    TICK_STEP :: "				int step_fixed = (int)floor(step * FIXPOINT_FRAC_MUL);\n";
    TICK_STEP_FIXED :: #string END
				if (!(step >= 0 && step <= SAMPLE_GRANULARITY)) // jai-libs: as above
					step = 0;
				int step_fixed = (int)floor(step * FIXPOINT_FRAC_MUL);
END;
    // With a step of 0, the loop before this writes nothing.
    REST :: "				// Handle panning and channel expansion (and/or shrinking)\n";
    REST_FIXED :: #string END
				// jai-libs: clear what wasn't written, or the voice before this one is heard again, or uninitialized memory.
				if (outofs < aSamplesToRead)
				{
					for (j = 0; j < voice->mChannels; j++)
						memset(aScratch + j * aBufferSize + outofs, 0, sizeof(float) * (aSamplesToRead - outofs));
				}

				// Handle panning and channel expansion (and/or shrinking)
END;
    LOOP :: #string END
									while (readcount < SAMPLE_GRANULARITY && voice->seek(voice->mLoopPoint, mScratch.mData, mScratchSize) == SO_NO_ERROR)
									{
										voice->mLoopCount++;
										int inc =
END;
    LOOP_FIXED :: #string END
									while (readcount < SAMPLE_GRANULARITY && seek_to_loop_point(voice) == SO_NO_ERROR) // jai-libs
									{
										voice->mLoopCount++;
										int inc =
END;
    TICK_SEEK :: #string END
									while (readcount < SAMPLE_GRANULARITY && voice->seek(voice->mLoopPoint, mScratch.mData, mScratchSize) == SO_NO_ERROR)
									{
										voice->mLoopCount++;
										readcount +=
END;
    TICK_SEEK_FIXED :: #string END
									while (readcount < SAMPLE_GRANULARITY && seek_to_loop_point(voice) == SO_NO_ERROR) // jai-libs
									{
										voice->mLoopCount++;
										readcount +=
END;
    TICK_LOOP :: "										readcount += voice->getAudio(voice->mResampleData[0] + readcount, SAMPLE_GRANULARITY - readcount, SAMPLE_GRANULARITY);\n";
    TICK_LOOP_FIXED :: #string END
										int inc = voice->getAudio(voice->mResampleData[0] + readcount, SAMPLE_GRANULARITY - readcount, SAMPLE_GRANULARITY);
										readcount += inc;
										if (inc == 0) break; // jai-libs: as for audible voices
END;
    MUST_TICK :: #string END
			// error from here. And asserting could be bad, too.
			return;
END;
    MUST_TICK_FIXED :: #string END
			// error from here. And asserting could be bad, too.
			mapResampleBuffers_internal(); // jai-libs: without buffers, the mixer crashes
			return;
END;
    LIVE :: "		char live[256];\n";
    LIVE_FIXED :: "		char live[VOICE_COUNT]; // jai-libs: was 256, and setMaxActiveVoiceCount takes more\n";

    // A filter that keeps NaN in its state would be silent for good, so none gets into one.
    INTO_FILTERS :: "						// Run the per-stream filters to get our source data\n";
    INTO_FILTERS_FIXED :: #string END
						make_finite(voice->mResampleData[0], SAMPLE_GRANULARITY * voice->mChannels); // jai-libs

						// Run the per-stream filters to get our source data
END;
    FROM_FILTER :: #string END
									voice->mChannels,
									voice->mSamplerate,
									mStreamTime);
END;
    FROM_FILTER_FIXED :: #string END
									voice->mChannels,
									voice->mSamplerate,
									mStreamTime);
								make_finite(voice->mResampleData[0], SAMPLE_GRANULARITY * voice->mChannels); // jai-libs
END;
    INTO_GLOBAL_FILTERS :: "		mixBus_internal(mOutputScratch.mData, aSamples, aStride, mScratch.mData, 0, (float)mSamplerate, mChannels, mResampler);\n";
    INTO_GLOBAL_FILTERS_FIXED :: #string END
		mixBus_internal(mOutputScratch.mData, aSamples, aStride, mScratch.mData, 0, (float)mSamplerate, mChannels, mResampler);
		make_finite(mOutputScratch.mData, aStride * mChannels); // jai-libs
END;
    FROM_GLOBAL_FILTER :: "				mFilterInstance[i]->filter(mOutputScratch.mData, aSamples, aStride, mChannels, (float)mSamplerate, mStreamTime);\n";
    FROM_GLOBAL_FILTER_FIXED :: #string END
				mFilterInstance[i]->filter(mOutputScratch.mData, aSamples, aStride, mChannels, (float)mSamplerate, mStreamTime);
				make_finite(mOutputScratch.mData, aStride * mChannels); // jai-libs
END;
    OUTPUT :: "		clip_internal(mOutputScratch, mScratch, aStride, globalVolume[0], globalVolume[1]);\n";
    OUTPUT_FIXED :: #string END
		// jai-libs: the clipper makes full level of NaN and infinity, so none may get there. The samples are finite already.
		mPostClipScaler = finite_or_zero(mPostClipScaler);
		clip_internal(mOutputScratch, mScratch, aStride, finite_or_zero(globalVolume[0]), finite_or_zero(globalVolume[1]));
END;
    changes := Change.[
        .{ FINITE, trim_right(FINITE_FIXED, "\n") },
        .{ VOICE, VOICE_FIXED },
        .{ STEP, STEP_FIXED },
        .{ TICK_STEP, TICK_STEP_FIXED },
        .{ REST, REST_FIXED },
        .{ trim_right(LOOP, "\n"), trim_right(LOOP_FIXED, "\n") },
        .{ trim_right(TICK_SEEK, "\n"), trim_right(TICK_SEEK_FIXED, "\n") },
        .{ TICK_LOOP, TICK_LOOP_FIXED },
        .{ MUST_TICK, MUST_TICK_FIXED },
        .{ LIVE, LIVE_FIXED },
        .{ INTO_FILTERS, INTO_FILTERS_FIXED },
        .{ FROM_FILTER, FROM_FILTER_FIXED },
        .{ INTO_GLOBAL_FILTERS, INTO_GLOBAL_FILTERS_FIXED },
        .{ FROM_GLOBAL_FILTER, FROM_GLOBAL_FILTER_FIXED },
        .{ OUTPUT, OUTPUT_FIXED },
    ];
    return changed_copy(source, "core/soloud", changes);
}

// src/core/soloud_audiosource.cpp, with seeking that stays within the buffer.
fixed_audio_source :: (source: string) -> string {
    BELOW_ZERO :: "		double offset = aSeconds - mStreamPosition;\n";
    BELOW_ZERO_FIXED :: #string END
		if (!(aSeconds > 0)) // jai-libs: NaN and times before the start
			aSeconds = 0;
		double offset = aSeconds - mStreamPosition;
END;
    // At another speed, the position that is heard isn't quite the one that is read, so it counts from the start. At the normal
    // speed, forward is from where it is, as it was.
    FORWARD :: "		if (offset <= 0)\n		{\n";
    FORWARD_FIXED :: #string END
		if (offset > 0 && mSamplerate != mBaseSamplerate && rewind() == SO_NO_ERROR) // jai-libs: at another speed, from the start
			offset = aSeconds;
		else if (offset <= 0)
		{
END;
    DISCARD :: "		int samples_to_discard = (int)floor(mSamplerate * offset);\n";
    DISCARD_FIXED :: #string END
		const double discard = floor(mBaseSamplerate * offset); // jai-libs: the sound's own rate, and a number that an int holds
		int samples_to_discard = !(discard > 0) ? 0 : discard < 0x7fffffff ? (int)discard : 0x7fffffff;
END;
    changes := Change.[
        .{ BELOW_ZERO, BELOW_ZERO_FIXED },
        .{ FORWARD, FORWARD_FIXED },
        .{ DISCARD, DISCARD_FIXED },
    ];
    return changed_copy(source, "core/soloud_audiosource", changes);
}

// src/audiosource/wav/soloud_wavstream.cpp, with streams that can be looped and sought.
fixed_wav_stream :: (source: string) -> string {
    SEEK :: #string END
	result WavStreamInstance::seek(double aSeconds, float* mScratch, unsigned int mScratchSize)
	{
		if (mCodec.mOgg)
		{
			int pos = (int)floor(mBaseSamplerate * aSeconds);
END;
    SEEK_FIXED :: #string END
	result WavStreamInstance::seek(double aSeconds, float* mScratch, unsigned int mScratchSize)
	{
		// jai-libs: NaN and times before the start are the start, and a place at or past the end is the end.
		if (!(aSeconds > 0))
			aSeconds = 0;
		const double place = floor(mBaseSamplerate * aSeconds);
		const bool at_end = !(place < mParent->mSampleCount);
		const unsigned int frame = at_end ? mParent->mSampleCount - 1 : (unsigned int)place;
		if (mFile == NULL || mParent->mSampleCount == 0)
			return INVALID_PARAMETER;
		if (mParent->mFiletype == WAVSTREAM_OGG && mCodec.mOgg) // jai-libs: the type, as mCodec is a union
		{
END;
    // stb_vorbis_seek leaves the rest of a packet to stb_vorbis_get_samples_*, and SoLoud calls stb_vorbis_get_frame_float.
    OGG :: #string END
			stb_vorbis_seek(mCodec.mOgg, pos);
			// Since the position that we just sought to might not be *exactly*
			// the position we asked for, we're re-calculating the position just
			// for the sake of correctness.
			mOffset = stb_vorbis_get_sample_offset(mCodec.mOgg);
END;
    OGG_FIXED :: #string END
			// jai-libs: to the packet that holds the frame, and then past what's before it there.
			if (!stb_vorbis_seek_frame(mCodec.mOgg, frame))
			{
				mOggFrameSize = mOggFrameOffset = 0;
				return UNKNOWN_ERROR;
			}
			const unsigned int start = stb_vorbis_get_sample_offset(mCodec.mOgg);
			mOggFrameSize = stb_vorbis_get_frame_float(mCodec.mOgg, NULL, &mOggOutputs);
			mOggFrameOffset = at_end ? mOggFrameSize : frame - start;
			if (mOggFrameOffset > mOggFrameSize)
				mOggFrameOffset = mOggFrameSize;
			mOffset = at_end ? mParent->mSampleCount : frame;
END;
    OTHERS :: "			return AudioSourceInstance::seek(aSeconds, mScratch, mScratchSize);\n";
    OTHERS_FIXED :: #string END
			// jai-libs: each decoder's own way. The general one decodes everything before the place, at each loop. The decoders
			// stop at the last frame, so that is read to get to the end.
			bool ok = false;
			switch (mParent->mFiletype)
			{
			case WAVSTREAM_FLAC: ok = drflac_seek_to_pcm_frame(mCodec.mFlac, frame) != 0; break;
			case WAVSTREAM_MP3: ok = drmp3_seek_to_pcm_frame(mCodec.mMp3, frame) != 0; break;
			case WAVSTREAM_WAV: ok = drwav_seek_to_pcm_frame(mCodec.mWav, frame) != 0; break;
			}
			if (!ok)
				return UNKNOWN_ERROR;
			mOffset = frame;
			if (at_end)
			{
				float last[MAX_CHANNELS];
				getAudio(last, 1, 1);
			}
			mStreamPosition = aSeconds;
			return 0;
END;
    FLAC :: "							aBuffer[k * aSamplesToRead + i + j] = tmp[j * mCodec.mFlac->channels + k];\n";
    FLAC_FIXED :: "							aBuffer[k * aBufferSize + i + j] = tmp[j * mCodec.mFlac->channels + k]; // jai-libs: aBufferSize\n";
    MP3 :: "							aBuffer[k * aSamplesToRead + i + j] = tmp[j * mCodec.mMp3->channels + k];\n";
    MP3_FIXED :: "							aBuffer[k * aBufferSize + i + j] = tmp[j * mCodec.mMp3->channels + k]; // jai-libs: aBufferSize\n";
    WAV :: "							aBuffer[k * aSamplesToRead + i + j] = tmp[j * mCodec.mWav->channels + k];\n";
    WAV_FIXED :: "							aBuffer[k * aBufferSize + i + j] = tmp[j * mCodec.mWav->channels + k]; // jai-libs: aBufferSize\n";
    changes := Change.[
        .{ SEEK, SEEK_FIXED },
        .{ OGG, OGG_FIXED },
        .{ OTHERS, OTHERS_FIXED },
        .{ FLAC, FLAC_FIXED },
        .{ MP3, MP3_FIXED },
        .{ WAV, WAV_FIXED },
    ];
    return changed_copy(source, "audiosource/wav/soloud_wavstream", changes);
}

// Writes src/<name>.cpp with the changes to a copy next to it. Stops the build if what a change replaces isn't there
// exactly once, so that an upgrade can't silently leave one out.
changed_copy :: (source: string, name: string, changes: [] Change) -> string {
    text, ok := read_entire_file(tprint("%/src/%.cpp", source, name));
    if !ok die("cannot read %.cpp", name);
    for changes {
        found, left, right := split_from_left(text, it.before);
        if !found || contains(right, it.before) die("%.cpp changed upstream: expected this once:\n%", name, it.before);
        text = join(left, it.after, right);
    }
    path := tprint("%/src/%_fixed.cpp", source, name);
    MARK :: "// Changed by jai-libs: see its bindings/soloud/tools/build_libs.jai. This isn't the original file.\n";
    if !write_entire_file(path, join(MARK, text)) die("cannot write %", path);
    return path;
}

// Every function soloud_c.h declares, except Openmpt's, plus the shim's.
public_symbols :: (header: string) -> [] string {
    text, ok := read_entire_file(header);
    if !ok die("cannot read %", header);
    names: [..] string;
    for line: split(text, "\n") {
        open_at := find_index_from_left(line, "(");
        if open_at < 0 || begins_with(line, " ") || begins_with(line, "\t") || begins_with(line, "/") || !contains(line, "_") continue;
        begin := open_at;
        while begin > 0 && line[begin - 1] != #char " " && line[begin - 1] != #char "*" begin -= 1;
        name := slice(line, begin, open_at - begin);
        if begins_with(name, "Openmpt_") continue;
        array_add(*names, name);
    }
    if names.count < 400 die("only found % functions in %", names.count, header);
    for SHIM_EXPORTS array_add(*names, it);
    return names;
}

merge_linux :: (objects: [] string, keep: string, merged: string, api: [] string, work: string, platform: string) {
    // COMDAT groups must be resolved now: left in place they keep their signature's name, and a later link could
    // discard our private copy in favor of someone else's.
    joined := tprint("%/soloud-%-all.o", work, platform);
    args: [..] string;
    array_add(*args, option_or("ld", "ld"), "-r", "-o", joined, "--force-group-allocation");
    array_add(*args, ..objects);
    run(..args);
    run(option_or("objcopy", "objcopy"), "--strip-debug", tprint("--keep-global-symbols=%", keep), joined, merged);
    check_exports(merged, api);
}

// Everything not listed becomes local when `ld -r` is given a list. If this linker refuses, a plain merge still works:
// the shim's operators are weak, so only a clash with another copy of dr_wav and friends would then show up.
merge_macos :: (objects: [] string, keep: string, merged: string) {
    args: [..] string;
    array_add(*args, "ld", "-r", "-o", merged, "-exported_symbols_list", keep);
    array_add(*args, ..objects);
    if run(..args, may_fail = true) == 0 return;
    print("warning: ld -r with an export list failed, so bundled symbols stay global\n");
    args.count = 0;
    array_add(*args, "ld", "-r", "-o", merged);
    array_add(*args, ..objects);
    run(..args);
}

// Fails unless the object defines exactly the public names and needs nothing from a C++ runtime.
check_exports :: (path: string, api: [] string) {
    tool := option_or("nm", "nm");
    result, out, err := run_command(tool, "-g", path, capture_and_return_output = true);
    if result.type != .EXITED || result.exit_code != 0 die("% failed: %", tool, err);
    exported := 0;
    for line: split(out, "\n") {
        fields: [..] string;
        for split(line, " ") if it.count array_add(*fields, it);
        if fields.count < 2 continue;
        name := fields[fields.count - 1];
        if fields.count >= 3 {
            if !array_find(api, name) die("% is still global in %", name, path);
            exported += 1;
        } else if begins_with(name, "_Z") || begins_with(name, "__cxa_pure") || begins_with(name, "__gxx") || begins_with(name, "_Unwind") {
            die("% still needs % from a C++ runtime", path, name);
        }
    }
    if exported != api.count die("% public names, but % global definitions", api.count, exported);
    print("exports exactly the % public symbols; no C++ runtime needed\n", exported);
}

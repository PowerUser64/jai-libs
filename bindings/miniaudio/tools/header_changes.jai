// The changes to miniaudio.h, all in its JACK backend. build_libs.jai compiles the changed copy. tests/jack.jai has a test for each.
//
// Ports past the end. Starting a device connects each physical port of the server to a port of the device, and read as many of the device's as
//   the server has at that moment. The device has as many as there were when it was opened. So with a sound card that was plugged in since, it read
//   past the end of its list, and starting failed at best. The device's own number is the limit now, and it's connected to the first ones.
//
// A client left behind. Opening a device fails where the server has no physical port of that kind, as without a microphone, if a callback can't
//   be set, or if there's no memory for the list of the device's ports. The JACK client stayed open then, with its threads, and its callbacks had
//   the address of a device that was no more: when the server ended, miniaudio stopped that device. Without memory, the list of the server's
//   ports stayed too, and with both sides at once the capture side's buffer.
#import "Basic";
#import "String";

change_header :: (header: string) -> string {
    text := header;

    LOOP :: "        for (i = 0; ppServerPorts[i] != NULL; ++i) {\n";
    CAPTURE  :: "            const char* pClientPort = ((ma_jack_port_name_proc)pContext->jack.jack_port_name)((ma_jack_port_t*)pDevice->jack.ppPortsCapture[i]);\n";
    PLAYBACK :: "            const char* pClientPort = ((ma_jack_port_name_proc)pContext->jack.jack_port_name)((ma_jack_port_t*)pDevice->jack.ppPortsPlayback[i]);\n";
    SERVER   :: "            const char* pServerPort = ppServerPorts[i];\n";
    text = replace_once(text, join(LOOP, SERVER, CAPTURE,, temp),  join("        for (i = 0; i < pDevice->capture.internalChannels && ppServerPorts[i] != NULL; ++i) { /* jai-libs: without the limit */\n", SERVER, CAPTURE,, temp));
    text = replace_once(text, join(LOOP, SERVER, PLAYBACK,, temp), join("        for (i = 0; i < pDevice->playback.internalChannels && ppServerPorts[i] != NULL; ++i) { /* jai-libs: without the limit */\n", SERVER, PLAYBACK,, temp));

    // Each of these returned without closing the client.
    CLOSE  :: "ma_device_uninit__jack(pDevice); /* jai-libs: the client stayed open */\n";
    for string.["Failed to set process callback.", "Failed to set buffer size callback."] {
        line := tprint("        ma_log_post(ma_device_get_log(pDevice), MA_LOG_LEVEL_ERROR, \"[JACK] %\");\n", it);
        text = replace_once(text, line, join("        ", CLOSE, line,, temp));
    }
    for string.["Capture", "Playback"] {
        line := tprint("pDevice->jack.pClient, NULL, MA_JACK_DEFAULT_AUDIO_TYPE, ma_JackPortIsPhysical | ma_JackPortIs%);\n        if (ppPorts == NULL) {\n", ifx it == "Capture" then "Output" else "Input");
        text = replace_once(text, line, join(line, "            ", CLOSE,, temp));
    }
    // Without memory for the list of the device's ports. For playback, closing frees the capture side's list as well, which was all it freed.
    FREE_LIST :: "((ma_jack_free_proc)pDevice->pContext->jack.jack_free)((void*)ppPorts); /* jai-libs: the server's list stayed */\n";
    NO_CAPTURE_LIST  :: "        if (pDevice->jack.ppPortsCapture == NULL) {\n";
    NO_PLAYBACK_LIST :: "        if (pDevice->jack.ppPortsPlayback == NULL) {\n";
    text = replace_once(text, join(NO_CAPTURE_LIST, "            return MA_OUT_OF_MEMORY;\n",, temp),
        join(NO_CAPTURE_LIST, "            ", FREE_LIST, "            ", CLOSE, "            return MA_OUT_OF_MEMORY;\n",, temp));
    text = replace_once(text, join(NO_PLAYBACK_LIST, "            ma_free(pDevice->jack.ppPortsCapture, &pDevice->pContext->allocationCallbacks);\n",, temp),
        join(NO_PLAYBACK_LIST, "            ", FREE_LIST, "            ", CLOSE,, temp));

    MARK :: "/* Changed by jai-libs: see bindings/miniaudio/tools/header_changes.jai there. This isn't the original file. */\n";
    return join(MARK, text);
}

#scope_file

replace_once :: (text: string, old: string, new: string) -> string {
    found, before, after := split_from_left(text, old);
    again := found && contains(after, old);
    if !found || again { print("header_changes.jai: % is in miniaudio.h % times. Has it changed?\n", old, ifx again then "several" else "0"); exit(1); }
    return join(before, new, after);
}

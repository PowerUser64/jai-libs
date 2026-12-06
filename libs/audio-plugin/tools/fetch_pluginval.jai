// Downloads pluginval 1.0.4 (Tracktion, tag v1.0.4, commit ed19c2c16b57a6d94db391bea3ef4a80b769d5bf) for this machine,
// checks its SHA-256 and unpacks it to .build/pluginval/, printing the program's path. For CI and maintainers:
//   jaic tools/fetch_pluginval.jai -interp
// There's no release build for linux-arm64. There, build that commit with CMake, as CI does (see audio-plugin.yml).
// pluginval is GPL-3.0: it only runs beside the plugins, as a separate program, and nothing of it is linked or
// committed.
#load "../../../tools/build_common.jai";

BASE :: "https://github.com/Tracktion/pluginval/releases/download/v1.0.4/";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    platform := host_platform();
    name, sha, program := "", "", "";
    if platform == {
        case "linux-x64";   name, sha, program = "pluginval_Linux.zip", "c01c49d8063965c4c2dea8324468336768f5c9139e0b1caebde14c2400b55352", "pluginval";
        case "macos-arm64"; #through;
        case "macos-x64";   name, sha, program = "pluginval_macOS.zip", "3c4c533bda0c5059eea3ddaea752d757ee2025041f0f47e6bcb0e87f6082b29f", "pluginval.app/Contents/MacOS/pluginval";
        case "windows-x64"; name, sha, program = "pluginval_Windows.zip", "c08e61ce3b96db41636f8ec7e76f4c7e2c13ebdac7fa1b5a1f52b4f32ec715ab", "pluginval.exe";
        case; die("fetch_pluginval: pluginval 1.0.4 has no release build for %; see the top of this file for building it", platform);
    }
    dest := ".build/pluginval";
    fetch_and_unpack(tprint("%1%2", BASE, name), sha, tprint("%/%", dest, name), dest);
    path := tprint("%/%", dest, program);
    if !file_exists(path) die("fetch_pluginval: no % in %", program, name);
    #if OS != .WINDOWS run("chmod", "+x", path);
    print("fetch_pluginval: % is ready\n", path);
}

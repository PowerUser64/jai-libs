// Downloads clap-validator 0.4.1, the release built from commit 152b9823e992d782c5c1fd33bca0295478b919aa, for this
// machine, checks its SHA-256 and unpacks it to .build/clap-validator/clap-validator(.exe). For CI and maintainers:
//   jaic tools/fetch_validator.jai -interp
// There's no release build for linux-arm64. There, build that commit with Rust's cargo, as CI does:
//   cargo install --locked --git https://github.com/free-audio/clap-validator --rev 152b9823e992d782c5c1fd33bca0295478b919aa --root .build/clap-validator-cargo
// clap-validator is MIT-licensed, and only runs beside the plugins: nothing of it is linked or committed.
#load "../../../tools/build_common.jai";

BASE :: "https://github.com/free-audio/clap-validator/releases/download/0.4.1/clap-validator-0.4.1-127-g152b982-";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    platform := host_platform();
    name, sha := "", "";
    if platform == {
        case "linux-x64";   name, sha = "ubuntu-22.04.zip", "49edadcfb407ea0dd946ce418300e853fbd2660fa4b0d00e4f19ff8eef24ad90";
        case "macos-arm64"; name, sha = "macos-15-aarch64.zip", "719a0248ea431718bb7c92c8a0b9a78afa0bb23d692cf452e80973fe8b89282d";
        case "macos-x64";   name, sha = "macos-15-x86_64.zip", "c40d28171e581313bc5053e8de887035dcd2942cd733569e80a466cb11a03c25";
        case "windows-x64"; name, sha = "windows.zip", "d935c3af0a45c3911ea2e900f4aa5d6709dac82bb485f0c4ce28648ab2cd0c10";
        case; die("fetch_validator: clap-validator 0.4.1 has no release build for %; see the top of this file for building it", platform);
    }
    dest := ".build/clap-validator";
    fetch_and_unpack(tprint("%1%2", BASE, name), sha, tprint("%/%", dest, name), tprint("%/zip", dest));
    #if OS == .WINDOWS {
        if !copy_file(tprint("%/zip/clap-validator.exe", dest), tprint("%/clap-validator.exe", dest)) die("fetch_validator: no clap-validator.exe in the zip");
    } else {
        // Inside the zip, which is checked above, is a .tar.gz holding the program.
        inner := "";
        for file_list(tprint("%/zip", dest)) if ends_with(it, ".tar.gz") inner = it;
        if !inner die("fetch_validator: no .tar.gz in %", name);
        bytes, ok := read_entire_file(inner);
        if !ok die("fetch_validator: can't read %", inner);
        limits: Archive_Limits;
        limits.max_archive = 1 << 30; limits.max_entry = 1 << 30; limits.max_total = 1 << 30;
        archive, failure := read_archive(cast([] u8) bytes, .TAR_GZIP, limits);
        if failure.kind != .NONE die("fetch_validator: %: %", inner, failure);
        found := false;
        for e, i: archive.entries {
            if e.kind != .FILE || e.name != "clap-validator" continue;
            entry, entry_failure := read_entry(*archive, i);
            if entry_failure.kind != .NONE die("fetch_validator: %: %", e.name, entry_failure);
            write_entire_file(tprint("%/clap-validator", dest), entry.bytes.data, entry.bytes.count);
            found = true;
        }
        if !found die("fetch_validator: no clap-validator in %", inner);
        run("chmod", "+x", tprint("%/clap-validator", dest));
    }
    print("fetch_validator: % is ready\n", dest);
}

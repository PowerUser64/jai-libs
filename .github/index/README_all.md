# jai-libs: every library for {platform}

{count} libraries for Jai, from <https://github.com/PowerUser64/jai-libs>, in one `modules` folder. Each is the package that was released, with the version in [VERSIONS.md](VERSIONS.md).

{note}

**Not every library is ready for use.** Some can damage or lose files: look at a library's status in the [list of libraries](https://github.com/PowerUser64/jai-libs#libraries) before you use it.

## With Jacket

You need [Jacket](https://github.com/matteopolak/jacket) and a linker: {linker}.

1. Put this `modules` folder beside your `main.jai`. If you have a `modules` folder there already, move the libraries you want into it.
2. Write a program, such as this `main.jai`:

```jai
#import "Basic";
#import "zstd";
Blake3 :: #import "blake3";

main :: () {
    text := "Hello, jai-libs! Hello, jai-libs! Hello, jai-libs!";
    packed, error := compress(text, level = 19);
    if error.kind { print("%\n", error_text(error)); exit(1); }
    print("% bytes -> % bytes\n", text.count, packed.count);
    print("BLAKE3: %\n", Blake3.to_hex(Blake3.hash(text)));
}
```

3. Compile and run it:

```sh
{commands}
```

Your program contains only the libraries it imports. Jacket finds a `modules` folder beside the source file by itself. If the folder is elsewhere, name it: `jaic main.jai -import_dir <path to modules> -exe main`.

## With the official compiler

[VERSIONS.md](VERSIONS.md) says what is known to work there for each version. That's for Linux x64: nothing has been tried on other platforms.

- **This download hasn't been tried there.** A program using zstd from a folder like this one, from the repository, compiled and ran on Linux x64 with `jai main.jai -import_dir <folder> -exe main`. Give the absolute path of `modules`.
- In a build file, put this folder before the ones that are in `import_path` already. Otherwise another module named `blake3` can be found first.

## Each library

Its folder has a `README.md` with a quick start, examples in `examples/`, and `PACKAGE.txt`.{windows_note}

**staffpad-timestretch is in `modules-gpl`**, beside `modules`, as it's under the GPL. No program finds it there by itself. To use it, name that folder: `jaic main.jai -import_dir modules-gpl -exe main`.

## Licenses

See the note at the top. [LICENSES.md](LICENSES.md) lists each library's license, and where the texts are. If you distribute a program, include the texts for the libraries it contains.

The source of the libraries under the LGPL, and of some others, is in the same release as this file. LICENSES.md names the archives.

## Is the download intact?

`SHA256SUMS` in the same release has the checksum of each file, and [index.json](https://github.com/PowerUser64/jai-libs/releases/latest/download/index.json) has the ones of the newest release, under `all`.

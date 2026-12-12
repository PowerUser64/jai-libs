# Changes to taglib

Only what can break a program or matters for your files, newest first. Versions are those of the packages.

## 2.3.2-3: files that `save` destroyed

**Up to 2.3.2-2, `save` could destroy a file's audio and report success:**

- when the tags grew and the disk had no room for that;
- in fragmented MP4 and M4A files that store absolute positions, with any amount of room;
- in some files whose extension was wrong, such as an M4A named `.mp3`.

In a WAV or AIFF that doesn't say how long its audio is, or claims more than it has, `save` put the tags before or into the audio, where they're heard as noise.

In a Matroska file with FLAC in it, it could put the tags into the middle of the file, if the file was opened from memory or its name didn't say what it is.

Calling it twice on one open MP4 or Matroska file could leave a file that TagLib can't open.

Now it succeeds, or fails and leaves the file as it was. [What can still go wrong](README.md#writing-to-peoples-files) is in the README.

What else can change for a program:

| What | Now |
|---|---|
| A file with a wrong extension | Opens as what it is, or is `.UNSUPPORTED_FORMAT` |
| A Shorten file | `read_only` is true, as TagLib can't write it |
| `save` on a WAV or AIFF that doesn't say how long its audio is, or ends with something that isn't a chunk | `.INVALID_FILE` |
| `save` with something that's too large for the format, or a name that TagLib can't write | `.REJECTED` |
| `save` after something else has changed or replaced the file | `.IO` |
| `save` when the audio has to move | Waits for the disk, so it can take longer |
| `set_pictures` with several of one type in an APE tag | `.REJECTED`. One of each type is kept |
| Several artists in a WMA | Joined with " / " |

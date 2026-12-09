// Against the audio-plugin package: the library, and miniaudio beside it, as its standalone wrapper uses it.
#import "Basic";
Plugin :: #import "audio-plugin";
Miniaudio :: #import "miniaudio";

main :: () {
    info: Plugin.Plugin_Info;
    assert(info.id.count == 0);
    version := Miniaudio.miniaudio_version();
    assert(version.count > 0);
    print("audio-plugin, with miniaudio %\n", version);
}

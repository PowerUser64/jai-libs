// Downloads the RFC 6716/8251 test vectors into .build/opus_newvectors/, for tests/vectors.jai. 75 MB; maintainers
// and CI only, since the test skips itself without them:
//   jaic tools/fetch_testvectors.jai -interp
#load "../../../tools/build_common.jai";

URL    :: "https://opus-codec.org/static/testvectors/opus_testvectors-rfc8251.tar.gz";
SHA256 :: "6b26a22f9ba87b2b836906a9bb7afec5f8e54d49553b1200382520ee6fedfa55";

main :: () {
    set_working_directory(tprint("%..", #filepath));
    if file_exists(".build/opus_newvectors/testvector12.bit") { print("the test vectors are already in .build/opus_newvectors\n"); return; }
    fetch_and_unpack(URL, SHA256, ".build/opus_testvectors-rfc8251.tar.gz", ".build");
    if !file_exists(".build/opus_newvectors/testvector12.bit") die("the archive didn't hold opus_newvectors/testvector12.bit");
    file_delete(".build/opus_testvectors-rfc8251.tar.gz");
    print("unpacked the test vectors into .build/opus_newvectors\n");
}

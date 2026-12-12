# Models for sherpa-onnx

What `tools/fetch_model.jai` downloads, the licenses, and how int8 models differ from those in 32-bit floats. For everything else, see [README.md](README.md).

## What the tool gets

It's in [a clone of jai-libs](https://github.com/PowerUser64/jai-libs/tree/trunk/bindings/sherpa-onnx), not in packages. `fetch_model <name> dir=<path>` puts a model somewhere other than `models/`. Each file is pinned to a commit or release and checked by SHA-256.

| Name | Model | Size | Folder or file in `models/` |
|---|---|---|---|
| `offline` | Zipformer transducer, English, in 32-bit floats and int8 | 123 MB | `sherpa-onnx-zipformer-small-en-2023-06-26` |
| `online` | Streaming zipformer transducer, English, in 32-bit floats and int8 | 134 MB | `sherpa-onnx-streaming-zipformer-en-20M-2023-02-17` |
| `whisper` | OpenAI's Whisper `tiny.en`, int8 | 104 MB | `sherpa-onnx-whisper-tiny.en` |
| `keywords` | Zipformer keyword spotter, English, int8 | 6 MB | `sherpa-onnx-kws-zipformer-gigaspeech-3.3M-2024-01-01` |
| `vad` | Silero VAD v5 | 2 MB | `silero_vad_v5.onnx` |
| `speaker` | NeMo SpeakerNet | 22 MB | `nemo_en_speakerverification_speakernet.onnx` |
| `voice` | Piper's `en_US-kristin-medium`, without a lexicon | 64 MB | `vits-piper-en_US-kristin-medium` |
| `tts` | The same voice, with upstream's English lexicon, `lexicon-en-us.txt` | 70 MB | The same |

- **The files come one by one** from Hugging Face and upstream's releases, as Jai's archive reader can't unpack upstream's `.tar.bz2`.
- **The keyword spotter's files** are on a third-party mirror on Hugging Face, as upstream's own needs a login. Their hashes are those of the files in upstream's archive.
- **The Piper voice** is the one of 64 MB. The one of 21 MB is only in a `.tar.bz2`.

## Licenses

As the makers of each state them:

| Name | License | Trained on |
|---|---|---|
| `offline` | [Apache-2.0](https://huggingface.co/csukuangfj/sherpa-onnx-zipformer-small-en-2023-06-26) | LibriSpeech, [CC BY 4.0](https://www.openslr.org/12/) |
| `online` | [Apache-2.0](https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-en-20M-2023-02-17) | LibriSpeech, as above |
| `whisper` | [MIT, "code and model weights"](https://github.com/openai/whisper#license) | Audio ["collected from the internet"](https://github.com/openai/whisper/blob/main/model-card.md) |
| `keywords` | Apache-2.0, in `README.md` of [upstream's archive](https://github.com/k2-fsa/sherpa-onnx/releases/tag/kws-models) | GigaSpeech, whose [terms](https://huggingface.co/datasets/speechcolab/gigaspeech) say "Researcher shall use the Database only for non-commercial research and educational purposes" |
| `vad` | [MIT](https://github.com/snakers4/silero-vad/blob/master/LICENSE) | "Huge corpora" that aren't named |
| `speaker` | [NeMo's](https://catalog.ngc.nvidia.com/orgs/nvidia/teams/nemo/models/speakerverification_speakernet), Apache-2.0 | VoxCeleb 1 and 2, which state a license only [for their metadata](https://www.robots.ox.ac.uk/~vgg/data/voxceleb/vox1.html), CC BY-SA 4.0; MUSAN, [CC BY 4.0](https://www.openslr.org/17/) |
| `voice` | [Public domain](https://brycebeattie.com/files/tts/) | Recordings from LibriVox, public domain |
| `tts` | **The lexicon's isn't stated:** see below | As `voice` |

**The lexicon in `tts`** is made from CMUdict and an "en_list", as the file says. That's very probably espeak-ng's, which is under the GPL version 3 or later: 187 of that file's 190 phrases are in it.

## Int8 or 32-bit floats

Many folders have each model in both. See [the README](README.md#int8-models) for which one is taken.

**What an int8 model hears can depend on the computer.** With the streaming model `online` and one test clip, GitHub's machines give three different texts: what the 32-bit model gives, one with another last word, which the model mishears anyway, and, on one Windows machine, one without its first three words.

The 32-bit model gives upstream's text wherever it was tried, on that Windows machine too. It wasn't tried on the machine with the other last word. The offline int8 model gives the right text everywhere it was tried.

**The likely cause is the processor, but that isn't shown.** [ONNX Runtime's documentation](https://onnxruntime.ai/docs/performance/model-optimizations/quantization.html#data-type-selection) says of x64 processors without VNNI instructions that the instruction it uses for 8-bit models "might suffer from saturation issues", that this is generally "not a big issue for the final result", but that "if you do encounter a large accuracy drop, it may be caused by saturation", and that "There is no such issue on other CPU architectures (x64 with VNNI and Arm®)".

**Clips that are decoded together affect each other,** probably because they share the range that the numbers are scaled by. With `decode(recognizer, streams)`, the streaming int8 model loses the first three words of one clip when another is decoded with it. With 32-bit floats, each gives what it gives alone.

**What the floats cost,** with one thread on a Ryzen AI Max+ 395, which has VNNI:

| Model | Processor time for a second of speech, in floats | Compared with int8 | Size compared with int8 |
|---|---|---|---|
| `offline` | 0.012 s | About 1.3 times | About 3.4 times |
| `online` | 0.032 s | About 1.4 times | About twice |

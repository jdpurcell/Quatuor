# swift-stem-fission

A song taken apart into **vocals, drums, bass and everything else**, on your Mac's GPU. A native Swift
port of Meta's [Stem Fission](https://github.com/facebookresearch/stem-fission), on Apple's Core AI: no
Python, no server, no key.

```swift
import StemFission

let separator = try await FissionSeparator(.small, folder: models.appending(path: FissionModel.small.folderName()))
let song = try await separator.separate(contentsOf: url)
song["vocals"]          // [left, right], at the song's own rate and exactly its length
```

This vendored package requires macOS 27. See [UPSTREAM.md](UPSTREAM.md) for Quatuor’s external-weight graphs.

## The models

| | Meta's name | Makes | Parameters | Download | Peak memory |
|---|---|---|---|---|---|
| `.small` | `v1-Small` | vocals, drums, bass, other | 444M | 892 MB | 3.3 GB |
| `.large` | `v1-Large` | vocals, drums, bass, other | 1034M | 2.2 GB | 7.0 GB |
| `.dereverb` | `dereverb-v1-Large` | vocals, reverb, from an isolated vocal | 909M | 1.9 GB | 5.0 GB |

Peak memory is for all the stems with the 16-bit Core AI files, measured in the `stems` command. The 32-bit files took
5.9, 13.2 and 9.0 GB, and the large model for its vocals alone 5.7 GB. The first run on a Mac can take about 1 GB more.

`other` in the large model, and `reverb`, are the input minus the other stems, so those sum back to it
exactly. The small model makes all four itself, and they only nearly do.

The models are at [arraypress/stems-fission](https://huggingface.co/arraypress/stems-fission), a folder for
each model and precision:

| Folder | Holds |
|---|---|
| `stems-fission-small-float16` | `separator.aimodel` |
| `stems-fission-large-float16` | `encoder`, `vocals`, `drums` and `bass.aimodel` |
| `stems-fission-dereverb-float16` | `encoder` and `vocals.aimodel` |
| the same, ending `-float32` | the same files, worked out in 32 bits |

`FissionModel.folderName(for:)` and `fileNames` give the names. `Tools/export_coreai.py` makes the
`.aimodel` files from Meta's own checkpoints.

Core AI fits a model to the Mac it is on the first time it is loaded, which takes a while, and keeps the
result until the next macOS update.

## What can be chosen

Everything Meta's code lets you choose. Leave it out for Meta's own choice.

```swift
let options = FissionOptions(stems: ["vocals"], quality: .high)
let separator = try await FissionSeparator(.large, folder: folder, options: options)
```

| Option | What it does |
|---|---|
| `stems` | Only these. The large model has a network for each of vocals, drums and bass and runs only those asked for; its `other` needs all three |
| `quality` | `.medium`: one pass, every moment covered by two chunks. `.high`: three passes (large only). `.highest`: and four chunks. Small defaults to medium, the others to highest |
| `passes` | 1 to 12, instead of the quality's. Only the large model refines; it was trained for three, and more repeat the third |
| `overlap` | 1 to 16 chunks over each moment, instead of the quality's |
| `precision` | `.half` or `.full`, for a difference far below hearing. A Core AI model is made in one or the other, so there it follows the folder |

## Checked against Meta's code

The same audio through Meta's PyTorch in 32-bit floats, and through this port. Decibels are how far the
difference lies below the stem.

| What | Core AI, float16 | Core AI, float32 |
|---|---|---|
| small, one 8-second chunk: drums, bass, other, vocals | 65.5, 61.2, 63.1, 65.2 dB | 70.7, 65.6, 67.2, 68.9 dB |
| large, one chunk, vocals, one pass | 59.8 dB | 68.3 dB |
| large, the same after three passes | 62.2 dB | 67.8 dB |
| dereverb, one chunk | 75.5 dB | 79.4 dB |
| small, a 14-second clip at 48 kHz (resampling, chunks and fades) | 67.7 dB | 70.9 dB |
| dereverb, the same clip | 74.3 dB | 79.4 dB |

## Work and memory

The large model works through every chunk once for each stem and each pass. At its default, `.highest`, that
is six times the work of `.medium`; asking for one stem is a third of it. The small model is far lighter.

The attention over a frame's 1,025 frequencies is worked out a hundred frames at a time.
Frames do not see each other there, so the answer is the same, and it takes far less memory.

Let go of the separator to have its memory back.

## Licence

MIT. Derived from Meta's code (MIT, `LICENSES/STEM-FISSION-LICENSE.txt`). The weights are Meta's, MIT;
their audio encoder is derived from [PupuM2D](https://github.com/sizigi/PupuM2D), also MIT
(`LICENSES/PUPUM2D-LICENSE.txt`).

> R. Dunn, L. Polisi, Z. Qian, J. Cheng, G.-P. Yang. *Stem Fission: Source Separation Using Pre-learned
> Embeddings.* 2026. [arXiv:2612.27694](https://arxiv.org/abs/2612.27694)

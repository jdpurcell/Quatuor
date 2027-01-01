# /// script
# requires-python = ">=3.11"
# dependencies = ["stem-fission @ git+https://github.com/facebookresearch/stem-fission@68b464e", "soundfile", "numpy"]
# ///
"""What Meta's own code makes of a clip, for ParityTests to hold the port to.

    uv run Tools/reference.py <clip.wav, stereo, 44.1 kHz> <folder of Meta's .pt files> <output folder> [small|large|dereverb ...]

For each model: one 8-second chunk, one pass (`large`: its vocals network), in
32-bit floats on the CPU. For large also the chunk after three passes; for the
others a whole clip at 48 kHz, which covers resampling, chunking and fades. Raw float32 files, channels one after another.
"""
import sys
from pathlib import Path

import soundfile as sf
import torch
from stem_fission import StemSeparator

NAMES = {"small": "v1-Small", "large": "v1-Large", "dereverb": "dereverb-v1-Large"}


def main(clip: str, weights: str, output: str, *models: str) -> None:
    out = Path(output)
    out.mkdir(parents=True, exist_ok=True)
    audio, rate = sf.read(clip, dtype="float32", always_2d=True)
    assert rate == 44100 and audio.shape[1] == 2
    audio = torch.from_numpy(audio.T.copy())
    chunk = audio[:, : 8 * rate]
    chunk.numpy().tofile(out / "chunk.f32")
    for model in models or NAMES:
        separator = StemSeparator.from_pretrained(NAMES[model], stems=["vocals"], quality="medium", device="cpu", weights_dir=weights)
        with torch.inference_mode():
            separator.encoder(chunk[None]).numpy().tofile(out / f"{model}-features.f32")
            separator._separate_chunk(chunk).numpy().tofile(out / f"{model}-chunk.f32")
            if model == "large":
                separator.passes = 3
                separator._separate_chunk(chunk).numpy().tofile(out / "large-refined.f32")
            else:
                song = audio[:, : 14 * rate + 1234]
                song.numpy().tofile(out / "song.f32")
                stems = separator.separate(song, 48000)  # the same samples, called 48 kHz
                stems["vocals"].numpy().tofile(out / f"{model}-song-vocals.f32")
        print(model, "done", flush=True)


if __name__ == "__main__":
    main(*sys.argv[1:])

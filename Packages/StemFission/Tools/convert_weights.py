# /// script
# requires-python = ">=3.11"
# dependencies = ["torch", "safetensors", "numpy"]
# ///
"""Meta's Stem Fission checkpoints, rewritten as the safetensors this library reads.

    uv run Tools/convert_weights.py <folder of Meta's .pt files> <output folder>

Format and precision only: float32 to float16, and convolution kernels moved
to MLX's channels-last order. Names and values are otherwise untouched. Each
source must match the hash in its own file name, and every tensor written is
read back and compared. The .pt files: huggingface.co/facebook/stem-fission
"""
import hashlib
import sys
from pathlib import Path

import numpy as np
import torch
from safetensors.numpy import load_file, save_file

MODELS = {
    "stems-fission-small": {
        "encoder": "stem-fission-v1-Small-encoder-da2aaa09.pt",
        "separator": "stem-fission-v1-Small-separator-967e9642.pt",
    },
    "stems-fission-large": {
        "encoder": "stem-fission-v1-Large-encoder-8045edcd.pt",
        "vocals": "stem-fission-v1-Large-vocals-9b7b98a7.pt",
        "drums": "stem-fission-v1-Large-drums-d6cba0a7.pt",
        "bass": "stem-fission-v1-Large-bass-ebeedc44.pt",
    },
    "stems-fission-dereverb": {
        "encoder": "stem-fission-dereverb-v1-Large-encoder-1b0c2502.pt",
        "vocals": "stem-fission-dereverb-v1-Large-separator-c089cc9b.pt",
    },
}


def converted(name: str, tensor: torch.Tensor) -> np.ndarray:
    if name.endswith(".weight") and tensor.ndim >= 3:
        tensor = tensor.movedim(1, -1)
    return np.ascontiguousarray(tensor.half().numpy())


def main(source: Path, output: Path) -> None:
    for model, parts in MODELS.items():
        (output / model).mkdir(parents=True, exist_ok=True)
        for part, file in parts.items():
            with open(source / file, "rb") as handle:
                digest = hashlib.file_digest(handle, "sha256").hexdigest()
            expected = file.removesuffix(".pt").rsplit("-", 1)[1]
            if not digest.startswith(expected):
                sys.exit(f"{file} is damaged: sha256 {digest}")
            state = torch.load(source / file, map_location="cpu", weights_only=True, mmap=True)
            target = output / model / f"{part}.safetensors"
            save_file({k: converted(k, v) for k, v in state.items()}, target, metadata={"source": file, "sha256": digest})
            written = load_file(target)
            assert written.keys() == state.keys()
            for name, tensor in state.items():
                assert np.isfinite(written[name]).all(), name
                assert np.array_equal(written[name], converted(name, tensor)), name
            print(f"{model}/{part}.safetensors  {len(written)} tensors  {target.stat().st_size / 1e6:.0f} MB")


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]))

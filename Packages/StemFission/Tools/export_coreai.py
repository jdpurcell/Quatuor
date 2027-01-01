# /// script
# requires-python = "==3.12.*"
# dependencies = [
#     "stem-fission @ git+https://github.com/facebookresearch/stem-fission@68b464e",
#     "coreai-torch==0.4.4", "coreai-core==1.0.0", "torch==2.13.0", "numpy", "soundfile",
# ]
# ///
"""Meta's Stem Fission checkpoints as the Core AI models this library runs.

    uv run Tools/export_coreai.py <folder of Meta's .pt files> <output folder> [folder name ...]
    uv run Tools/export_coreai.py --check <folder of Meta's .pt files> <clip.wav, stereo, 44.1 kHz>

Makes stems-fission-{small,large,dereverb}-{float16,float32}, or only those named. Every
weight is stored in 16 bits; float32 models widen them as they are used and calculate in 32.
The .pt files: huggingface.co/facebook/stem-fission. Each must match the hash in its own name.

A model holds everything between a chunk's spectrograms and its masks. The Fourier transforms,
the mel spectrogram, the passes and the joins are the library's (Core/CoreAINetworks.swift).
Meta's modules run as they are but for four things, none of which changes the answer:

- complex rotary embeddings are written as cosines and sines;
- a chunk is always eight seconds, with masks that say where its audio ends;
- the norms are worked out in 32 bits, because their epsilon (1e-24) does not fit in 16;
- attention runs over a slice of its rows at a time. They do not see each other, and it is
  most of the difference between 5 GB of memory and 14.

--check holds the rewritten networks to Meta's own forward pass, in 32-bit floats.
"""
import hashlib
import json
import math
import shutil
import sys
import time
from pathlib import Path

import torch
import torch.nn as nn
import torch.nn.functional as F
from stem_fission import encoder as E
from stem_fission import separator as S
from stem_fission.models import MODELS

CHUNK = 8 * S.SAMPLE_RATE
FRAMES, STEPS, TOKENS = 800, 200, 1600
SPECTRUM = (801, 1025)
NAMES = {"small": "v1-Small", "large": "v1-Large", "dereverb": "dereverb-v1-Large"}
SMALL_STEMS = ("drums", "bass", "other", "vocals")
# Rows at a time in the spectral, time and band attention; 0 is all of them.
SLICES = {"small": (100, 0, 0), "large": (100, 64, 200), "dereverb": (100, 64, 200)}


def load(weights: Path, cls, config, name: str) -> nn.Module:
    with open(weights / name, "rb") as handle:
        digest = hashlib.file_digest(handle, "sha256").hexdigest()
    if not digest.startswith(name.removesuffix(".pt").rsplit("-", 1)[1]):
        sys.exit(f"{name} is damaged: sha256 {digest}")
    state = torch.load(weights / name, map_location="cpu", weights_only=True, mmap=True)
    with torch.device("meta"):
        module = cls(config)
    module.load_state_dict({k: v.float() for k, v in state.items()}, assign=True)
    return module.eval().requires_grad_(False)


def rotate(x, cos, sin):
    """Turns each pair of neighbouring channels."""
    a, b = x.unflatten(-1, (-1, 2)).unbind(-1)
    return torch.stack((a * cos - b * sin, a * sin + b * cos), -1).flatten(-2)


def sliced(fn, x, size: int):
    """`fn` on `size` rows of x at a time."""
    if not size or x.shape[0] <= size:
        return fn(x)
    return torch.cat([fn(x[i : i + size]) for i in range(0, x.shape[0], size)], 0)


class Rms(nn.Module):
    """RMSNorm, worked out in 32 bits."""

    def __init__(self, norm):
        super().__init__()
        self.weight, self.eps = norm.weight, norm.eps

    def forward(self, x):
        y = x.float()
        return (y * torch.rsqrt(y.square().mean(-1, keepdim=True) + self.eps)).to(x.dtype) * self.weight


class Encoder(nn.Module):
    """mel [1,800,128], rotary [2,1600,h/2], token_mask [1600], interpolation [800,200] -> features [1,800,layers,1024]"""

    def __init__(self, m):
        super().__init__()
        self.m = m

    def pool(self, x):
        return x.unflatten(-1, (E.POOLED_DIM, -1)).mean(-1).unflatten(1, (-1, E.PATCHES_PER_STEP)).flatten(-2)

    def block(self, b, x, cos, sin, mask):
        q, k, v = b.qkv(b.attention_norm(x)).unflatten(-1, (3, b.heads, -1)).permute(2, 0, 3, 1, 4)
        y = F.scaled_dot_product_attention(rotate(q, cos, sin), rotate(k, cos, sin), v, attn_mask=mask)
        x = x + b.attention_out(y.transpose(1, 2).flatten(-2))
        gate, value = b.feed_forward_in(b.feed_forward_norm(x)).chunk(2, dim=-1)
        return x + b.feed_forward_out(F.silu(gate) * value)

    def forward(self, mel, rotary, token_mask, interpolation):
        m, (cos, sin), mask = self.m, (rotary[0], rotary[1]), token_mask[None, None, None, :]
        x = m.patch_norm(m.patch_embedding(mel.unsqueeze(1)).permute(0, 2, 3, 1).flatten(1, 2))
        seen = [self.pool(x)]
        for i, b in enumerate(m.blocks):
            x = self.block(b, x, cos, sin, mask)
            if i == len(m.blocks) - 1:
                x = m.norm(x)
            seen.append(self.pool(x))
        steps = torch.stack(seen, 2)
        layers = steps.shape[2]
        frames = (interpolation @ steps.flatten(2)[0]).unflatten(-1, (layers, -1))[None]
        return F.layer_norm(frames, (E.FEATURE_DIM,))


class Separator(nn.Module):
    """spectrum [1,c,801,1025], features, frame_mask [800] (and pass [passes], one of them 1) -> masks"""

    def __init__(self, m, spectral=0, time=0, band=0):
        super().__init__()
        self.m, self.spectral, self.time, self.band = m, spectral, time, band
        for module in list(m.modules()):
            for name, child in list(module.named_children()):
                if isinstance(child, nn.RMSNorm):
                    setattr(module, name, Rms(child))
        angles = torch.outer(torch.arange(SPECTRUM[0]), 10000 ** (-torch.arange(0, S.HEAD_DIM, 2) / S.HEAD_DIM))
        self.register_buffer("cos", angles.cos())
        self.register_buffer("sin", angles.sin())

    def attention(self, a, x):
        cos, sin = self.cos[: x.shape[1]], self.sin[: x.shape[1]]
        x = a.norm(x)
        q, k, v = a.qkv(x).unflatten(-1, (3, a.heads, S.HEAD_DIM)).permute(2, 0, 3, 1, 4)
        y = F.scaled_dot_product_attention(rotate(q, cos, sin), rotate(k, cos, sin), v, attn_mask=a.bias)
        if a.value_gain is not None:
            y = y + a.value_gain * v
        return a.out((y.transpose(1, 2) * a.gate(x).sigmoid().unsqueeze(-1)).flatten(-2))

    def block(self, b, x, size):
        def run(x):
            x = x + self.attention(b.attention, x)
            if b.conv is not None:
                x = x + b.conv(x)
            return b.norm(x + b.feed_forward(x))

        return sliced(run, x, size)

    def axial(self, layer, x):  # [1, frames, bands, width]
        x = self.block(layer.time, x[0].transpose(0, 1), self.time).transpose(0, 1)
        return self.block(layer.band, x, self.band)[None]

    def across(self, a, x):  # the spectral attention, [frames, keys, width]
        def run(x):
            k, v = a.key_value(a.norm(x)).unflatten(-1, (a.heads, 2, -1)).permute(3, 0, 2, 1, 4)
            q = a.queries.expand(x.shape[0], -1, -1, -1)
            y = a.out(F.scaled_dot_product_attention(q, k, v, attn_mask=a.bias).transpose(1, 2).flatten(-2))
            value, gate = a.feed_forward_in(a.feed_forward_norm(y)).chunk(2, dim=-1)
            return y + a.feed_forward_out(value * F.silu(gate))

        return sliced(run, x, self.spectral)

    def adapt(self, a, features, keep):
        x = (features * a.layer_weight).sum(2) + a.layer_bias
        x = a.proj_out(F.gelu(a.proj_in(x))) * keep
        return a.conv(x.transpose(1, 2)).transpose(1, 2) * keep

    def forward(self, spectrum, features, frame_mask, pass_=None):
        m = self.m

        def hinted(x, i, stride):
            hint = self.adapt(m.adapters[i], features[:, ::stride], frame_mask[::stride][None, :, None])
            return x + F.pad(hint, (0, 0, 0, x.shape[1] - hint.shape[1])).unsqueeze(2)

        e, d = m.encoder, m.decoder
        x = e.norm_in(e.conv_in(spectrum).permute(0, 2, 3, 1))
        x = self.across(e.attention, x[0])[None].permute(0, 3, 1, 2)
        x = e.norm_out(e.conv_out(x).permute(0, 2, 3, 1))
        if pass_ is not None:
            x = x + pass_ @ m.pass_embedding
        x = hinted(x, 0, 1)
        skips, stride = [], 1
        for i, (layer, following) in enumerate(zip(m.layers, m.config.strides)):
            if following > stride:
                skips.append(x)
                x = m.downsample[len(skips) - 1](x)
            elif following < stride:
                skip = skips.pop()
                x = m.upsample[len(skips)](x, skip)
            stride = following
            x = hinted(self.axial(layer, x), i + 1, stride)
        x = d.conv_in(x.permute(0, 3, 1, 2)).permute(0, 2, 3, 1)
        return d.conv_out(self.across(d.attention, x[0])[None].permute(0, 3, 1, 2))


class Whole(nn.Module):
    """Both in one, for the model that answers once and has one network."""

    def __init__(self, encoder, separator):
        super().__init__()
        self.enc, self.sep = encoder, separator

    def forward(self, spectrum, mel, rotary, token_mask, interpolation, frame_mask):
        return self.sep(spectrum, self.enc(mel, rotary, token_mask, interpolation), frame_mask)


class Widened(nn.Module):
    """Weights kept in 16 bits, and widened to 32 as they are used."""

    def __init__(self, net):
        super().__init__()
        self.net = net.half()
        for path, value in list(net.named_buffers()):
            owner, _, name = path.rpartition(".")
            if name in ("cos", "sin"):
                net.get_submodule(owner).register_buffer(name, value.float())

    def forward(self, *x):
        return torch.func.functional_call(self.net, {k: v.float() for k, v in self.net.named_parameters()}, x)


# --- making the models ---------------------------------------------------------------------------


def parts(model: str) -> list[str]:
    return {"small": ["separator"], "large": ["encoder", "vocals", "drums", "bass"], "dereverb": ["encoder", "vocals"]}[model]


def network(weights: Path, model: str, part: str, dtype) -> tuple[nn.Module, dict, str]:
    """A part of a model, an example of each thing it takes, and what its answer is called."""
    spec = MODELS[NAMES[model]]
    half, layers = spec.encoder.dim // spec.encoder.heads // 2, spec.encoder.depth + 1
    listening = {"mel": torch.zeros(1, FRAMES, 128, dtype=dtype), "rotary": torch.zeros(2, TOKENS, half, dtype=dtype),
                 "token_mask": torch.ones(TOKENS, dtype=torch.bool), "interpolation": torch.zeros(FRAMES, STEPS, dtype=dtype)}
    if part == "encoder" or model == "small":
        encoder = Encoder(load(weights, E.AudioEncoder, spec.encoder, spec.encoder_weights))
        if part == "encoder":
            return encoder, listening, "features"
    separator = load(weights, S.Separator, spec.separator, spec.separator_weights[SMALL_STEMS if model == "small" else (part,)])
    refines, sources = separator.pass_embedding is not None, separator.inputs
    separator = Separator(separator, *SLICES[model])
    takes = {"spectrum": torch.zeros(1, 4 * sources, *SPECTRUM, dtype=dtype)}
    keep = {"frame_mask": torch.ones(FRAMES, dtype=dtype)}
    if model == "small":
        return Whole(encoder, separator), takes | listening | keep, "masks"
    takes |= {"features": torch.zeros(1, FRAMES, layers, 1024, dtype=dtype)} | keep
    return separator, takes | ({"pass": torch.zeros(3, dtype=dtype)} if refines else {}), "masks"


def export(weights: Path, model: str, part: str, precision: str, target: Path) -> None:
    import coreai_torch
    from coreai.runtime import AIModelAssetMetadata

    started, half = time.time(), precision == "float16"
    net, takes, answer = network(weights, model, part, torch.float16 if half else torch.float32)
    net = (net.half() if half else Widened(net)).eval()
    with torch.no_grad():
        program = torch.export.export(net, tuple(takes.values())).run_decompositions(coreai_torch.get_decomp_table())
    converter = coreai_torch.TorchConverter(mode=coreai_torch.TorchConverter.Mode.RELEASE)
    converter.add_exported_program(program, input_names=list(takes), output_names=[answer], entrypoint_name="main")
    metadata = AIModelAssetMetadata()
    metadata.author, metadata.license = "Meta Platforms, Inc. and affiliates", "MIT"
    metadata.model_description = description(model, part, precision)
    metadata.creation_date = int(time.time())
    if target.exists():
        shutil.rmtree(target)
    target.parent.mkdir(parents=True, exist_ok=True)
    converter.to_coreai().save_asset(target, metadata)
    size = sum(f.stat().st_size for f in target.rglob("*")) / 1e6
    print(f"{target.parent.name}/{target.name}  {size:.0f} MB, {time.time() - started:.0f} s", flush=True)


def description(model: str, part: str, precision: str) -> str:
    bits = "16-bit" if precision == "float16" else "32-bit, from 16-bit weights"
    return f"Stem Fission {NAMES[model]}, {part}, {bits}. Converted for Core AI from Meta's checkpoint."


# --- checking them against Meta's code -----------------------------------------------------------


def listened(encoder, chunk):
    """What the library works out for the encoder, for a chunk `[1, 2, samples]` of up to eight seconds."""
    samples = chunk.shape[-1]
    mono = E.resample(encoder._downmix(chunk), S.SAMPLE_RATE, E.SAMPLE_RATE)
    mel = E.log_mel_spectrogram(F.pad(mono, (0, max(0, E.STEP_LENGTH - mono.shape[-1]))))
    steps, frames = mel.shape[1] // 4, math.ceil(samples / S.HOP_LENGTH)
    filled = torch.zeros(1, FRAMES, 128)
    filled[:, : steps * 4] = mel[:, : steps * 4]
    turns = encoder._rotary(steps, torch.device("cpu"))
    rotary = torch.stack((torch.ones(TOKENS, turns.shape[1]), torch.zeros(TOKENS, turns.shape[1])))
    rotary[0, : steps * 8], rotary[1, : steps * 8] = turns.real, turns.imag
    at = torch.arange(frames) * (S.HOP_LENGTH / S.SAMPLE_RATE) * E.SAMPLE_RATE
    at = ((at - (E.STEP_LENGTH - 1) / 2) / E.STEP_LENGTH).clamp(0, steps - 1)
    left, rows = at.long(), torch.arange(frames)
    interpolation = torch.zeros(FRAMES, STEPS)
    interpolation.index_put_((rows, left), 1 - (at - left), accumulate=True)
    interpolation.index_put_((rows, (left + 1).clamp(max=steps - 1)), at - left, accumulate=True)
    return filled, rotary, torch.arange(TOKENS) < steps * 8, interpolation, (torch.arange(FRAMES) < frames).float()


def masked(net, sources, *rest):
    """Masks the spectrograms of `[sources, 2, samples]`, and sums them into `[outputs, 2, samples]`."""
    window = torch.hann_window(S.N_FFT)
    z = torch.stft(sources.flatten(0, 1), S.N_FFT, S.HOP_LENGTH, window=window, return_complex=True)
    z = z.transpose(1, 2).unflatten(0, sources.shape[:2])
    masks = net(torch.view_as_real(z).movedim(-1, 2).flatten(0, 2)[None], *rest)
    real, imaginary = masks.unflatten(1, (2, -1, z.shape[0], 2))[0].unbind(0)
    y = (torch.complex(real, imaginary) * z[None]).sum(1)
    out = torch.istft(y.flatten(0, 1).transpose(1, 2), S.N_FFT, S.HOP_LENGTH, window=window, length=CHUNK)
    return out.unflatten(0, (-1, 2))


def check(weights: Path, clip: str) -> None:
    import soundfile

    audio, rate = soundfile.read(clip, dtype="float32", always_2d=True)
    assert rate == S.SAMPLE_RATE and audio.shape[1] == 2
    for model in NAMES:
        spec = MODELS[NAMES[model]]
        encoder = load(weights, E.AudioEncoder, spec.encoder, spec.encoder_weights)
        for part in [p for p in parts(model) if p != "encoder"]:
            stems = SMALL_STEMS if model == "small" else (part,)
            original = load(weights, S.Separator, spec.separator, spec.separator_weights[stems])
            for seconds in (8, 3.1):
                chunk = torch.from_numpy(audio[: int(seconds * rate)].T.copy())[None]
                full, outputs = F.pad(chunk, (0, CHUNK - chunk.shape[-1])), original.outputs
                refines = original.pass_embedding is not None
                with torch.inference_mode():
                    want = original(full, encoder(chunk), 1)[0]
                    *listening, keep = listened(encoder, chunk)
                    sources = full.expand(original.inputs, -1, -1) / (outputs if refines else 1)
                    once = [torch.tensor([1.0, 0, 0])] if refines else []
                    got = masked(Separator(original, *SLICES[model]), sources, Encoder(encoder)(*listening), keep, *once)
                    if refines:
                        got = (got + (full - got.sum(0, keepdim=True)) / outputs)[: len(want)]
                for stem, a, b in zip(stems, want.double(), got.double()):
                    close = 10 * math.log10(a.square().sum() / (a - b).square().sum().clamp(min=1e-300))
                    print(f"{model} {stem}, {seconds} s: {close:.1f} dB", flush=True)
                    assert close > 100


if __name__ == "__main__":
    if sys.argv[1] == "--check":
        check(Path(sys.argv[2]), sys.argv[3])
    else:
        weights, output, *only = sys.argv[1:]
        for model in NAMES:
            for precision in ("float16", "float32"):
                folder = f"stems-fission-{model}-{precision}"
                if only and folder not in only:
                    continue
                for part in parts(model):
                    export(Path(weights), model, part, precision, Path(output) / folder / f"{part}.aimodel")

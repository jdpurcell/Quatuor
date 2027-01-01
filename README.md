# Quatuor

[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](./LICENSE)
![Platform](https://img.shields.io/badge/Platform-macOS%2027.0%2B-black?logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-orange?logo=swift)

*🇬🇧 English · 🇫🇷 [Français](./README.fr.md)*

A native macOS app for audio stem separation — isolate vocals, drums, bass and other instruments from any song using state-of-the-art deep learning, running entirely on the Apple Silicon GPU. Four stems: a quartet.

![Quatuor after separating a 4:32 song: four rows, Vocals in pink, Drums in orange, Bass in purple and Other in teal, each with its waveform, a volume slider, mute and solo buttons and an MP3 export button; a play bar and "Export all" above them](docs/img/stems.png)

## Features

- **Drag and drop** any audio file (MP3, WAV, FLAC, AIFF, M4A), or pick one with *Browse…*.
- **GPU-accelerated** separation via Core AI on Apple Silicon (Metal).
- **Stem Fission Small** favors speed. **Large** improves separation quality and requires at least 16 GB of unified memory.
- **Synchronised multi-track playback** — all stems in lock-step via `AVAudioEngine`, started on the same host time.
- **Mute / solo / volume** per stem — instant karaoke: mute the vocals and sing along.
- **Waveform view** with live progress and click-to-seek, **MP3, WAV and FLAC export** (single stem, batch, or the current mix). The export format is remembered between launches.
- English and French, following the system language.

| Ready to separate | Separating |
|---|---|
| ![A song loaded and not yet separated: its name, "4:32 · 44.1 kHz · 2 channels", its waveform in blue, and the buttons Cancel and Separate stems](docs/img/loaded.png) | ![Separation under way: "Separating…" above a progress bar at 29%](docs/img/separating.png) |

## Install

Download **`Quatuor-<version>.dmg`** from the [latest release](https://github.com/gwenn-ha-dev/Quatuor/releases/latest), open it and drag Quatuor onto Applications. The app is signed with a Developer ID and notarized by Apple: it opens with a double click. It needs a Mac with Apple Silicon and macOS 27.0 or later.

The first separation downloads the selected model from Hugging Face (892 MB for Small or 2.17 GB for Large). Use **Window → Models** to install or uninstall models. Quatuor keeps the weights in its Application Support folder for offline use and excludes them from backups.

To build from source instead:

```sh
git clone https://github.com/jdpurcell/Quatuor.git
cd Quatuor
make package      # build/Quatuor.app
```

## Usage

![The empty window: a dashed drop zone saying "Drop an audio file here", the accepted formats MP3 · WAV · FLAC · AIFF · M4A and a Browse… button](docs/img/drop.png)

1. Drop a song on the window. Quatuor shows its waveform, duration and sample rate.
2. Click **Separate stems**. The 4:32 song of these captures took about a minute on an M1 Pro.
3. Play the result, mute or solo stems, then choose **MP3**, **WAV** or **FLAC** and export one stem or all four with **Export all**. Use **Export mix** to save the entire song with the current volume, mute and solo settings. Exports are attenuated only to prevent clipping. Batch exports apply the same gain to all stems to preserve their balance. WAV and FLAC exports use 16-bit PCM.

**New** goes back to the drop zone; the separated stems are temporary files, deleted when you leave the result or quit.

## How it works

Quatuor runs Meta’s Stem Fission Small or Large on the GPU using Core AI, FP16 and the Medium preset. It stores each stem as a temporary 32-bit float WAV. Four synchronized `AVAudioPlayerNode` instances feed a mixer followed by a peak limiter for live playback. MP3 export uses LAME. WAV and FLAC export use Apple’s audio APIs.

`Stem`, `StemKind` and `StemPlayer` keep their names throughout the code: *stem* is the audio term for a separated track, and it stays the right word whatever the app is called.

## Build

| Command | What it does |
|---|---|
| `make build` | Release build, warnings are errors |
| `make test` | Run the test suite |
| `make run` | Launch the app |
| `make icon` | Regenerate `Resources/AppIcon.icns` |
| `make package` | Archive the app into `build/Quatuor.app` |
| `make sign` | Sign it with a Developer ID, notarize and staple it |
| `make dmg` | Build the notarized `build/Quatuor-<version>.dmg` |
| `make shots` | Retake the README captures (`outils/captures.sh`) |
| `make release-check` | Say whether `build/` is publishable |
| `make lint` | Check compliance with the project charter |
| `make help` | List every target |

## GitHub Actions builds

Every push to `main` (or a manual workflow run) tests the app, builds it with Xcode using a Developer ID signature, and uploads a signed, notarized DMG as an Actions artifact. The filename includes the UTC build date and short commit hash. Only the DMG is stapled; the app itself may need internet access on first launch after being copied out of the image.

Configure these repository Actions secrets:

- `APPLE_DEVID_APP_CERT_DATA`: base64-encoded Developer ID Application `.p12`, including its private key.
- `APPLE_DEVID_APP_CERT_PASS`: password for that `.p12`.
- `APPLE_ID_USER`: Apple ID for notarization.
- `APPLE_ID_PASS`: app-specific password for that Apple ID.

The team ID is derived from the certificate; no developer account is hard-coded in the project. This workflow uses `make build`, so it does not need the external Charte distribution scripts or an Xcode archive. Download the DMG from the workflow run’s **Artifacts** section.

## Dependencies

- [swift-stem-fission](https://github.com/arraypress/swift-stem-fission). Weights [ArrayPress](https://huggingface.co/arraypress/stems-fission). [Stem Fission, PupuM2D, ArrayPress](Quatuor/StemFission-Licenses.txt).
- [LAME](https://lame.sourceforge.io) 3.100 for MP3 encoding (LGPL), built from source by `make deps` and linked statically.

Everything else is Apple frameworks.

The README captures use "Happy Happy HardPopCoreTastic" by Mesostic, dedicated to the public domain ([CC0, Wikimedia Commons](https://commons.wikimedia.org/wiki/File:Happy_Happy_HardPopCoreTastic.ogg)).

## License

MIT © 2026-2027 gwenn-ha-dev and jdpurcell — see [LICENSE](./LICENSE).

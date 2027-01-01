# Stem Fission upstream

Imported from [ArrayPress swift-stem-fission](https://github.com/arraypress/swift-stem-fission/tree/aefc0099d514ff6b44b62f1eb44c1532ca43a19c) at commit `aefc0099d514ff6b44b62f1eb44c1532ca43a19c`.

Quatuor uses the Core AI product on macOS 27. The bundled FP16 graphs expose the weights as inputs so the specialized cache stays small. Each manifest records the exact offsets and shapes in the original ArrayPress files. The app verifies the pinned files before installation.

## Regenerating the graphs

Use Python 3.12, coreai-core 1.0.0 and NumPy 2.6.0 offline. The exporter uses internal compiler APIs. Neither the app nor its build needs Python.

Use the complete .aimodel directories from [the pinned revision](https://huggingface.co/arraypress/stems-fission/tree/259647a2626b0cb7b11578d64ca9b676a3cdb8e0). From this package directory, run the following with a fresh output directory and ROOT pointing at the downloaded repository.

```sh
mkdir generated
for size in small large; do
    for model in "$ROOT"/stems-fission-"$size"-float16/*.aimodel; do
        python Tools/externalize.py "$model" "generated/$size"
    done
done
```

Replace Sources/StemFission/Graphs with the generated contents. When updating the revision, update the file sizes and SHA-256 digests in ModelManager.swift together with the graphs and manifests.

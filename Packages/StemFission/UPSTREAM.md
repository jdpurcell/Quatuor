# Stem Fission upstream

Imported from [ArrayPress swift-stem-fission](https://github.com/arraypress/swift-stem-fission/tree/aefc0099d514ff6b44b62f1eb44c1532ca43a19c) at commit `aefc0099d514ff6b44b62f1eb44c1532ca43a19c`.

The initial import preserves the complete upstream tree. This file is the only addition. Quatuor links the local StemFission and StemFissionMLX products. MLX remains an external Swift package.

## Local changes

- Small FP16 compiles each axial layer once per input shape and evaluates the stack before decoding. Other configurations still evaluate each layer separately.
- The nine-tap depthwise convolutions pad the time axis explicitly to use a faster MLX kernel.
- Small FP16 limits the MLX buffer cache to 256 MiB and uses a 1,536 MiB soft allocation limit to slow new allocations while GPU work is pending. Both settings respect lower limits and are restored after separation.

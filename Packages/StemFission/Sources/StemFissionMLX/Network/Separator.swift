//
//  Separator.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//
//  The network that separates: it hears the encoder's account of a chunk and
//  masks the chunk's spectrogram.
//

import MLX
import StemFission

struct Separator {

    private static let channels = 2

    private let shape: SeparatorShape
    /// What it works on, and what it answers with: the refining network keeps
    /// an estimate of its stem and of everything else.
    private let inputs: Int
    private let outputs: Int
    private let transform = SpectrumTransform()
    private let encoder: SpectralEncoder
    private let decoder: SpectralDecoder
    private let passEmbedding: MLXArray?
    private let adapters: [Adapter]
    private let layers: [(MLXArray) -> MLXArray]
    private let compileLayers: Bool
    private let halve: [Halving]
    private let double: [Dense]

    init(_ scope: WeightScope, shape: SeparatorShape, features: Int, compileLayers: Bool) throws {
        self.shape = shape
        self.compileLayers = compileLayers
        (inputs, outputs) = (shape.sources, shape.outputs)
        let width = shape.width, channels = 2 * Self.channels * inputs
        encoder = try SpectralEncoder(scope["encoder"], shape: shape, channels: channels)
        decoder = try SpectralDecoder(scope["decoder"], shape: shape, channels: channels * outputs)
        passEmbedding = shape.refines ? try scope.tensor("pass_embedding", shape.refinementPasses, width) : nil
        adapters = try (0...shape.strides.count).map { try Adapter(scope["adapters"][$0], layers: features, width: width) }
        // Every window is padded to the same shape, so each layer reuses one graph.
        layers = try shape.strides.indices.map {
            let layer = try AxialLayer(scope["layers"][$0], shape: shape)
            return compileLayers ? MLX.compile(inputs: [], layer.callAsFunction) : layer.callAsFunction
        }
        let levels = (shape.strides.max() ?? 1).trailingZeroBitCount
        halve = try (0..<levels).map { try Halving(scope["downsample"][$0], width) }
        double = try (0..<levels).map { try Dense(scope["upsample"][$0]["proj"], width, width) }
    }

    /// Stereo `[2, samples]` to `[stems, 2, samples]`.
    ///
    /// - Parameters:
    ///   - features: From ``AudioEncoder``; may end before the audio does.
    ///   - passes: How often a refining network goes over its answer.
    ///   - onPass: Called after each pass, with how many that makes.
    func callAsFunction(_ mixture: MLXArray, features: MLXArray, passes: Int, onPass: (Int) throws -> Void) throws -> MLXArray {
        let hints = zip(adapters, [1] + shape.strides).map { adapter, step in
            adapter(features[0..., .stride(by: step)])
        }
        eval(hints)
        let mixture = mixture.expandedDimensions(axis: 0)
        guard let passEmbedding else {
            let answer = estimate(mixture, hints: hints, embedding: nil)
            eval(answer)
            try onPass(1)
            return answer
        }
        var estimates = broadcast(mixture / Float(outputs), to: [outputs] + mixture.shape.dropFirst())
        for pass in 0..<passes {
            estimates = estimate(estimates, hints: hints, embedding: passEmbedding[min(pass, passEmbedding.dim(0) - 1)])
            // What the estimates miss of the mixture is shared out between them.
            estimates = estimates + (mixture - estimates.sum(axis: 0, keepDims: true)) / Float(outputs)
            eval(estimates)
            try onPass(pass + 1)
        }
        return estimates[0..<shape.stems]
    }

    /// `[inputs, 2, samples]` to `[outputs, 2, samples]`.
    private func estimate(_ sources: MLXArray, hints: [MLXArray], embedding: MLXArray?) -> MLXArray {
        let samples = sources.dim(2)
        // [inputs · 2, frames, bins]
        let spectrum = transform(sources.reshaped(inputs * Self.channels, samples))
        let (frames, bins) = (spectrum.dim(1), spectrum.dim(2))
        let parts = stacked([spectrum.realPart(), spectrum.imaginaryPart()], axis: 1)
            .reshaped(2 * inputs * Self.channels, frames, bins).transposed(1, 2, 0)
        let masks = mask(parts.asType(hints[0].dtype), hints: hints, embedding: embedding).asType(.float32)
            .transposed(2, 0, 1).reshaped(2, outputs, inputs, Self.channels, frames, bins)
        let sources = spectrum.reshaped(1, inputs, Self.channels, frames, bins)
        let (a, b) = (masks[0], masks[1]), (c, d) = (sources.realPart(), sources.imaginaryPart())
        let real = (a * c - b * d).sum(axis: 1), imaginary = (a * d + b * c).sum(axis: 1)
        let masked = (real + imaginary.asImaginary()).reshaped(outputs * Self.channels, frames, bins)
        return transform.inverse(masked, samples: samples).reshaped(outputs, Self.channels, samples)
    }

    /// `[frames, bins, channels]` to the masks, `[frames, bins, channels · outputs]`.
    private func mask(_ spectrum: MLXArray, hints: [MLXArray], embedding: MLXArray?) -> MLXArray {
        var x = encoder(spectrum)
        if let embedding { x = x + embedding }
        x = hinted(x, hints[0])
        eval(x)
        var skips: [MLXArray] = []
        var step = 1
        for (index, layer) in layers.enumerated() {
            let next = shape.strides[index]
            if next > step {
                skips.append(x)
                x = halve[skips.count - 1](x)
            } else if next < step {
                let skip = skips.removeLast()
                x = doubled(x, skip: skip, through: double[skips.count])
            }
            step = next
            x = hinted(layer(x), hints[index + 1])
            // Compiled layers can stay queued until the decoder needs their result.
            if !compileLayers || index == layers.count - 1 { eval(x) }
        }
        return decoder(x)
    }

    /// Adds the encoder's hints to the frames that have them.
    private func hinted(_ x: MLXArray, _ hint: MLXArray) -> MLXArray {
        x + padded(hint, widths: [[0, x.dim(0) - hint.dim(0)], 0, 0])
    }

    /// Twice the frames, new ones halfway between their neighbours, plus what was there before halving.
    private func doubled(_ x: MLXArray, skip: MLXArray, through dense: Dense) -> MLXArray {
        let following = concatenated([x[1...], x[(x.dim(0) - 1)...]], axis: 0)
        let both = stacked([x, (x + following) / 2], axis: 1).reshaped(2 * x.dim(0), x.dim(1), x.dim(2))
        return both[0..<skip.dim(0)] + dense(skip)
    }

    /// Half the frames of `[frames, bands, width]`.
    private struct Halving {
        let convolution: ChannelConvolution
        let dense: Dense
        let norm: RootMeanSquare

        init(_ scope: WeightScope, _ width: Int) throws {
            convolution = try ChannelConvolution(scope["conv"], width, kernel: 5, stride: 2)
            dense = try Dense(scope["proj"], width, width)
            norm = try RootMeanSquare(scope["norm"], width)
        }

        func callAsFunction(_ x: MLXArray) -> MLXArray {
            silu(norm(dense(convolution(x.transposed(1, 0, 2))))).transposed(1, 0, 2)
        }
    }

    /// The encoder's layers, weighed up into one hint for each frame.
    private struct Adapter {
        let layerWeight: MLXArray
        let layerBias: MLXArray
        let input: Dense
        let output: Dense
        let convolution: ChannelConvolution

        init(_ scope: WeightScope, layers: Int, width: Int) throws {
            layerWeight = try scope.tensor("layer_weight", layers, AudioEncoder.featureWidth)
            layerBias = try scope.tensor("layer_bias", AudioEncoder.featureWidth)
            input = try Dense(scope["proj_in"], AudioEncoder.featureWidth, width)
            output = try Dense(scope["proj_out"], width, width)
            convolution = try ChannelConvolution(scope["conv"], width, kernel: 3)
        }

        /// `[1, frames, layers, featureWidth]` to `[frames, 1, width]`.
        func callAsFunction(_ features: MLXArray) -> MLXArray {
            let x = (features * layerWeight).sum(axis: 2) + layerBias
            return convolution(output(gelu(input(x)))).transposed(1, 0, 2)
        }
    }
}

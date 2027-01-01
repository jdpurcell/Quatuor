//
//  AudioEncoder.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//
//  The network that listens: a transformer over patches of a mel spectrogram
//  (PupuM2D), whose every layer tells the separators what is playing.
//

import Foundation
import MLX
import StemFission

struct AudioEncoder {

    static let pooled = 128
    /// The width of what the separators are told, per layer.
    static let featureWidth = EncoderInput.patchesPerStep * pooled

    private let shape: EncoderShape
    private let ear: EncoderEar
    private let patchWeight: MLXArray
    private let patchBias: MLXArray
    private let patchNorm: LayerScale
    private let blocks: [Block]
    private let norm: LayerScale

    init(_ scope: WeightScope, shape: EncoderShape) throws {
        self.shape = shape
        ear = EncoderEar(shape)
        patchWeight = try scope["patch_embedding"].tensor("weight", shape.width, EncoderInput.patch.frames, EncoderInput.patch.mels, 1)
        patchBias = try scope["patch_embedding"].tensor("bias", shape.width)
        patchNorm = try LayerScale(scope["patch_norm"], shape.width)
        blocks = try (0..<shape.depth).map { try Block(scope["blocks"][$0], width: shape.width, heads: shape.heads) }
        norm = try LayerScale(scope["norm"], shape.width)
    }

    /// Two channels at the separators' rate, to `[1, frames, layers, featureWidth]`:
    /// one row for each of their frames that starts within the audio.
    func callAsFunction(_ chunk: [[Float]]) -> MLXArray {
        let input = ear(chunk)
        return layerNorm(stretched(layers(input), to: input.positions), eps: 1e-5)
    }

    /// To `[1, steps, layers, featureWidth]`.
    private func layers(_ input: EncoderInput) -> MLXArray {
        let mel = MLXArray(input.mel, [1, input.steps * EncoderInput.patch.frames, EncoderInput.mels]).asType(patchWeight.dtype)
        let patches = conv2d(mel.expandedDimensions(axis: -1), patchWeight, stride: [EncoderInput.patch.frames, EncoderInput.patch.mels]) + patchBias
        let steps = input.steps, tokens = steps * EncoderInput.patchesPerStep, turns = [tokens, input.cosines.count / tokens]
        let turn = (cos: MLXArray(input.cosines, turns), sin: MLXArray(input.sines, turns))
        var x = patchNorm(patches.reshaped(1, tokens, shape.width))
        var features = [pool(x, steps: steps)]
        for (index, block) in blocks.enumerated() {
            x = block(x, turn: turn)
            if index == blocks.count - 1 { x = norm(x) }
            features.append(pool(x, steps: steps))
        }
        return stacked(features, axis: 2)
    }

    /// Averages each token down to `pooled` numbers and joins the tokens of a step.
    private func pool(_ x: MLXArray, steps: Int) -> MLXArray {
        x.reshaped(1, steps, EncoderInput.patchesPerStep * Self.pooled, -1).mean(axis: -1)
    }

    /// From the encoder's steps to the separators' frames, in straight lines between.
    private func stretched(_ features: MLXArray, to positions: [(step: Int, share: Float)]) -> MLXArray {
        let last = features.dim(1) - 1
        let a = features.take(MLXArray(positions.map { Int32($0.step) }), axis: 1)
        let b = features.take(MLXArray(positions.map { Int32(min($0.step + 1, last)) }), axis: 1)
        return a + MLXArray(positions.map(\.share), [positions.count, 1, 1]).asType(features.dtype) * (b - a)
    }

    /// Attention, then a gated feed-forward layer.
    private struct Block {
        let attentionNorm: LayerScale
        let inputs: Dense
        let output: Dense
        let feedNorm: LayerScale
        let feedIn: Dense
        let feedOut: Dense
        let heads: Int

        init(_ scope: WeightScope, width: Int, heads: Int) throws {
            attentionNorm = try LayerScale(scope["attention_norm"], width)
            inputs = try Dense(scope["qkv"], width, 3 * width)
            output = try Dense(scope["attention_out"], width, width)
            feedNorm = try LayerScale(scope["feed_forward_norm"], width)
            feedIn = try Dense(scope["feed_forward_in"], width, 8 * width)
            feedOut = try Dense(scope["feed_forward_out"], 4 * width, width)
            self.heads = heads
        }

        func callAsFunction(_ x: MLXArray, turn: (cos: MLXArray, sin: MLXArray)) -> MLXArray {
            let (n, length, width) = (x.dim(0), x.dim(1), x.dim(2))
            let parts = inputs(attentionNorm(x)).reshaped(n, length, 3, heads, width / heads).transposed(2, 0, 3, 1, 4)
            let seen = scaledDotProductAttention(queries: turned(parts[0], turn), keys: turned(parts[1], turn), values: parts[2],
                                                 scale: 1 / Float(width / heads).squareRoot(), mask: nil)
            let y = x + output(seen.transposed(0, 2, 1, 3).reshaped(n, length, width))
            let halves = feedIn(feedNorm(y)).split(parts: 2, axis: -1)
            return y + feedOut(silu(halves[0]) * halves[1])
        }

        /// Turns each pair of neighbouring channels, in full precision.
        private func turned(_ x: MLXArray, _ turn: (cos: MLXArray, sin: MLXArray)) -> MLXArray {
            let pairs = x.asType(.float32).reshaped(x.dim(0), x.dim(1), x.dim(2), -1, 2)
            let (a, b) = (pairs[.ellipsis, 0], pairs[.ellipsis, 1])
            return stacked([a * turn.cos - b * turn.sin, a * turn.sin + b * turn.cos], axis: -1).reshaped(x.shape).asType(x.dtype)
        }
    }
}

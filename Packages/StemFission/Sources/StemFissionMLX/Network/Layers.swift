//
//  Layers.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//
//  The small layers both networks are built from. Each is a value made straight
//  from the weights: nothing here is ever trained.
//

import MLX

/// `x · W + b`
struct Dense {
    let weight: MLXArray
    let bias: MLXArray?

    init(_ scope: WeightScope, _ input: Int, _ output: Int, bias hasBias: Bool = true) throws {
        weight = try scope.tensor("weight", output, input).T
        bias = hasBias ? try scope.tensor("bias", output) : nil
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        if let bias { addMM(bias, x, weight) } else { matmul(x, weight) }
    }
}

/// Layer normalisation with a learned scale and offset.
struct LayerScale {
    let weight: MLXArray
    let bias: MLXArray

    init(_ scope: WeightScope, _ width: Int) throws {
        weight = try scope.tensor("weight", width)
        bias = try scope.tensor("bias", width)
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray { layerNorm(x, weight: weight, bias: bias, eps: 1e-5) }
}

/// Divides by the root mean square, then scales.
struct RootMeanSquare {
    let weight: MLXArray
    let eps: Float

    init(_ scope: WeightScope, _ width: Int, eps: Float = 1e-24) throws {
        weight = try scope.tensor("weight", width)
        self.eps = eps
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray { rmsNorm(x, weight: weight, eps: eps) }
}

/// A convolution along the sequence of `[n, length, width]`, each channel on its own.
struct ChannelConvolution {
    let weight: MLXArray
    let bias: MLXArray
    let stride: Int

    init(_ scope: WeightScope, _ width: Int, kernel: Int, stride: Int = 1) throws {
        weight = try scope.tensor("weight", width, kernel, 1)
        bias = try scope.tensor("bias", width)
        self.stride = stride
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray {
        // Explicit padding lets MLX use a faster depthwise kernel for the nine-tap filters.
        let radius = weight.dim(1) / 2
        if weight.dim(1) == 9 {
            let extended = padded(x, widths: [0, [radius, radius], 0])
            return conv1d(extended, weight, stride: stride, groups: weight.dim(0)) + bias
        }
        return conv1d(x, weight, stride: stride, padding: radius, groups: weight.dim(0)) + bias
    }
}

/// A 3 × 3 convolution over `[n, frames, frequencies, width]`.
struct PictureConvolution {
    let weight: MLXArray
    let bias: MLXArray

    init(_ scope: WeightScope, _ input: Int, _ output: Int) throws {
        weight = try scope.tensor("weight", output, 3, 3, input)
        bias = try scope.tensor("bias", output)
    }

    func callAsFunction(_ x: MLXArray) -> MLXArray { conv2d(x, weight, padding: 1) + bias }
}

/// `x · sigmoid(x)`
func silu(_ x: MLXArray) -> MLXArray { x * sigmoid(x) }

/// The exact GELU.
func gelu(_ x: MLXArray) -> MLXArray { x * (1 + erf(x * Float(0.5).squareRoot())) / 2 }

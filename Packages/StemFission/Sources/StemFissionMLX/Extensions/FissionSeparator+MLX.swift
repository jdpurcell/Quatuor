//
//  FissionSeparator+MLX.swift
//  StemFissionMLX
//
//  Created by David Sherlock on 2026.
//

import Foundation
import MLX
import StemFission

extension FissionSeparator {

    /// Loads a model's safetensors into MLX: for macOS 15 and 26, and for weights already on disk.
    /// On macOS 27 the Core AI models are quicker.
    ///
    /// - Parameters:
    ///   - model: Which model.
    ///   - folder: Where its files are (``FissionModel/mlxFileNames``).
    ///   - options: What to make and how; Meta's own choices unless told otherwise. The files serve
    ///     either precision; nil is ``FissionPrecision/half``.
    /// - Throws: ``FissionError``.
    public init(mlx model: FissionModel, folder: URL, options: FissionOptions = FissionOptions()) throws {
        let plan = try FissionPlan(model, options)
        self.init(plan, engine: try MLXNetworks(plan, folder: folder, precision: options.precision ?? .half))
    }

    /// Hands back the memory of MLX separators that have gone.
    ///
    /// MLX keeps what a separator's weights took, up to 2 GB, in case it is wanted again. Call this
    /// after letting go of one, in an app that will carry on without it.
    public static func releaseMLXMemory() {
        Memory.clearCache()
    }
}

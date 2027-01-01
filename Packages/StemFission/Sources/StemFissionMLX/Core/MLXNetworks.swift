//
//  MLXNetworks.swift
//  StemFissionMLX
//
//  Created by David Sherlock on 2026.
//

import Foundation
import MLX
import StemFission

/// Meta's networks on MLX, from safetensors.
actor MLXNetworks: ChunkSeparating {

    nonisolated let precision: FissionPrecision
    private let model: FissionModel
    private let passes: Int
    private let encoder: AudioEncoder
    private let networks: [(stems: [String], separator: Separator)]

    init(_ plan: FissionPlan, folder: URL, precision: FissionPrecision) throws {
        let model = plan.model, type: DType = precision == .full ? .float32 : .float16
        (self.model, self.precision, passes) = (model, precision, plan.passes)
        encoder = try AudioEncoder(WeightScope(contentsOf: folder.appendingPathComponent("encoder.safetensors"), type: type), shape: model.encoder)
        networks = try plan.networks.map { network in
            let scope = try WeightScope(contentsOf: folder.appendingPathComponent(network.file + ".safetensors"), type: type)
            let separator = try Separator(scope, shape: model.shape, features: model.encoder.depth + 1,
                                          compileLayers: model == .small && precision == .half)
            return (network.stems, separator)
        }
    }

    func separate(_ chunk: [[Float]], onPass: @Sendable (Int) throws -> Void) async throws -> [[[Float]]] {
        let length = chunk[0].count, missing = ChunkPlan.length - length
        let audio = MLXArray(chunk[0] + chunk[1], [2, length])
        let features = encoder(chunk)
        eval(features)
        let full = if missing > 0 {
            // A nearly full chunk is mirrored to length; a short one is followed by silence.
            model.extendsEdges && length > ChunkPlan.length / 2
                ? SpectrumTransform.mirrored(audio, by: missing)[0..., missing...]
                : padded(audio, widths: [0, [0, missing]])
        } else { audio }
        return try networks.enumerated().flatMap { index, network in
            let answer = try network.separator(full, features: features, passes: passes) { try onPass(index * passes + $0) }
            return network.stems.indices.map { stem in
                (0..<2).map { side in answer[stem, side, 0..<length].asArray(Float.self) }
            }
        }
    }

    /// Freed buffers are handed back during a song and after it, rather than hoarded.
    nonisolated func begin() -> @Sendable () -> Void {
        let cache = Memory.cacheLimit
        let memory = Memory.memoryLimit
        if model == .small && precision == .half {
            // Limit queued GPU work separately from buffers retained for reuse.
            Memory.memoryLimit = min(memory, 1536 << 20)
            Memory.cacheLimit = min(cache, 256 << 20)
        } else {
            Memory.cacheLimit = 1 << 30
        }
        return {
            Memory.memoryLimit = memory
            Memory.cacheLimit = cache
            Memory.clearCache()
        }
    }
}

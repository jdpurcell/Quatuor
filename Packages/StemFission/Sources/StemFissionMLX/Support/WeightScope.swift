//
//  WeightScope.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//

import Foundation
import MLX
import StemFission

/// The weights under one name, as a layer sees them.
struct WeightScope {

    private let arrays: [String: MLXArray]
    private let prefix: String

    init(_ arrays: [String: MLXArray], prefix: String = "") {
        self.arrays = arrays
        self.prefix = prefix
    }

    /// A safetensors file, its numbers read as `type`.
    init(contentsOf file: URL, type: DType) throws {
        guard FileManager.default.fileExists(atPath: file.path) else { throw FissionError.fileMissing(file.path) }
        do { self.init(try loadArrays(url: file).mapValues { $0.dtype == type ? $0 : $0.asType(type) }) } catch {
            throw FissionError.badWeights("\(file.lastPathComponent) is not a safetensors file")
        }
    }

    /// The weights one level further in.
    subscript(_ name: String) -> WeightScope { WeightScope(arrays, prefix: prefix + name + ".") }
    subscript(_ index: Int) -> WeightScope { self["\(index)"] }

    /// One tensor, of exactly this shape.
    func tensor(_ name: String, _ shape: Int...) throws -> MLXArray {
        guard let array = arrays[prefix + name] else { throw FissionError.badWeights("it has no \(prefix + name)") }
        guard array.shape == shape else {
            throw FissionError.badWeights("\(prefix + name) is \(array.shape), not \(shape)")
        }
        return array
    }
}

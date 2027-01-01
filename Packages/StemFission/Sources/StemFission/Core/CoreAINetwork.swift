//
//  CoreAINetwork.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//

import Accelerate
import CoreAI
import Foundation

/// One `.aimodel`: named arrays in, one array out.
@available(macOS 27.0, *)
struct CoreAINetwork: Sendable {

    /// An array's name and shape.
    typealias Port = (name: String, shape: [Int])

    /// The type of number it calculates with, which its arrays have too.
    let scalar: NDArray.ScalarType
    private struct Tensor: Decodable {
        let offset: Int
        let shape: [Int]
    }

    private let weights: [String: NDArray]
    private let function: InferenceFunction
    private let output: Port

    /// - Parameters:
    ///   - inputs: What it must take. A model that takes anything else is another model's.
    ///   - output: What it must answer with.
    /// - Throws: ``FissionError/fileMissing(_:)`` or ``FissionError/badWeights(_:)``.
    init(contentsOf url: URL, weightsFolder: URL? = nil, inputs: [Port], output: Port) async throws {
        try Task.checkCancellation()
        let name = url.lastPathComponent
        guard FileManager.default.fileExists(atPath: url.path) else { throw FissionError.fileMissing(url.path) }
        let model: AIModel, loaded: InferenceFunction?
        do {
            // The GPU: on the CPU some answers come out wrong.
            model = try await AIModel(contentsOf: url, options: SpecializationOptions(preferredComputeUnitKind: .gpu))
            loaded = try model.loadFunction(named: "main")
        } catch { throw FissionError.badWeights("\(name): \(error.localizedDescription)") }
        guard let loaded, let facts = model.functionDescriptor(for: "main") else { throw FissionError.badWeights("\(name) has no main function") }

        func array(_ port: Port, _ value: InferenceValue.Descriptor?) throws -> NDArray.ScalarType {
            guard case .ndArray(let array)? = value, array.shape == port.shape else {
                throw FissionError.badWeights("\(name) is another model's: its \(port.name) is not \(port.shape)")
            }
            return array.scalarType
        }
        scalar = try array(output, facts.outputDescriptor(of: output.name))
        guard scalar == .float16 || scalar == .float32 else { throw FissionError.badWeights("\(name) answers in \(scalar)") }
        for port in inputs { _ = try array(port, facts.inputDescriptor(of: port.name)) }
        var parameters = [String: NDArray]()
        if let weightsFolder {
            let manifest = try Data(contentsOf: url.appendingPathExtension("json"))
            let tensors = try JSONDecoder().decode([String: Tensor].self, from: manifest)
            let file = weightsFolder.appending(path: name + "/main.mlirb")
            let data = try Data(contentsOf: file, options: .alwaysMapped)
            for (key, tensor) in tensors {
                try Task.checkCancellation()
                let count = tensor.shape.reduce(2, *)
                guard tensor.offset >= 0, tensor.offset <= data.count - count,
                      try array((key, tensor.shape), facts.inputDescriptor(of: key)) == .float16 else {
                    throw FissionError.badWeights("\(name): \(key)")
                }
                var value = NDArray(shape: tensor.shape, scalarType: .float16)
                let view = value.mutableView(as: Float16.self)
                guard view.isContiguous else { throw FissionError.badWeights(key) }
                view.withUnsafeMutablePointer { destination, _, _ in
                    _ = data.copyBytes(to: UnsafeMutableRawBufferPointer(start: destination, count: count),
                                       from: tensor.offset..<(tensor.offset + count))
                }
                parameters[key] = value
            }
        }
        weights = parameters
        guard Set(facts.inputNames) == Set(inputs.map(\.name)).union(parameters.keys) else {
            throw FissionError.badWeights("\(name) is another model's: it takes \(facts.inputNames.sorted().joined(separator: ", "))")
        }
        (function, self.output) = (loaded, output)
    }

    func callAsFunction(_ inputs: [String: NDArray]) async throws -> NDArray {
        try Task.checkCancellation()
        var answer = NDArray(shape: output.shape, scalarType: scalar)
        var views = InferenceFunction.MutableViews()
        views.insert(answer.mutableRawView(), for: output.name)
        _ = try await function.run(inputs: weights.merging(inputs) { _, input in input }, states: InferenceFunction.MutableViews(), outputViews: consume views)
        return answer
    }
}

@available(macOS 27.0, *)
extension NDArray {

    /// `values` as 16- or 32-bit floats.
    init(_ values: [Float], _ shape: [Int], as scalar: ScalarType) {
        self.init(shape: shape, scalarType: scalar)
        precondition(values.count == shape.reduce(1, *))
        values.withUnsafeBufferPointer { values in
            if scalar == .float16 {
                let view = mutableView(as: Float16.self)
                precondition(view.isContiguous)
                view.withUnsafeMutablePointer { to, _, _ in
                    var source = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: values.baseAddress!), height: 1, width: vImagePixelCount(values.count), rowBytes: 4 * values.count)
                    var target = vImage_Buffer(data: to, height: 1, width: vImagePixelCount(values.count), rowBytes: 2 * values.count)
                    vImageConvert_PlanarFtoPlanar16F(&source, &target, 0)
                }
            } else {
                let view = mutableView(as: Float.self)
                precondition(view.isContiguous)
                view.withUnsafeMutablePointer { to, _, _ in to.update(from: values.baseAddress!, count: values.count) }
            }
        }
    }

    init(_ values: [Bool]) {
        self.init(shape: [values.count], scalarType: .bool)
        let view = mutableView(as: Bool.self)
        view.withUnsafeMutablePointer { to, _, _ in for i in values.indices { to[i] = values[i] } }
    }

    /// Its numbers, as 32-bit floats.
    var floats: [Float] {
        let count = shape.reduce(1, *)
        return [Float](unsafeUninitializedCapacity: count) { to, written in
            if scalarType == .float16 {
                let view = view(as: Float16.self)
                precondition(view.isContiguous)
                view.withUnsafePointer { from, _, _ in
                    var source = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: from), height: 1, width: vImagePixelCount(count), rowBytes: 2 * count)
                    var target = vImage_Buffer(data: to.baseAddress!, height: 1, width: vImagePixelCount(count), rowBytes: 4 * count)
                    vImageConvert_Planar16FtoPlanarF(&source, &target, 0)
                }
            } else {
                let view = view(as: Float.self)
                precondition(view.isContiguous)
                view.withUnsafePointer { from, _, _ in to.baseAddress!.initialize(from: from, count: count) }
            }
            written = count
        }
    }
}

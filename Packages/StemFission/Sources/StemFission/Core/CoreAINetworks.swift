//
//  CoreAINetworks.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//
//  Meta's networks on Core AI. The models hold everything between a chunk's
//  spectrograms and the masks for it; the rest is worked out here, in 32-bit
//  floats. Tools/export_coreai.py makes them.
//

import Accelerate
import CoreAI
import Foundation

@available(macOS 27.0, *)
struct CoreAINetworks: ChunkSeparating {

    /// The models take whole chunks. A shorter one is filled up, and they are told where it ends.
    private static let frames = ChunkPlan.length / Spectrogram.hop
    private static let steps = 8 * EncoderInput.sampleRate / EncoderInput.stepLength
    private static let tokens = steps * EncoderInput.patchesPerStep

    let precision: FissionPrecision
    private let model: FissionModel
    private let passes: Int
    private let ear: EncoderEar
    private let transform = Spectrogram.transform()
    /// Listens on behalf of the networks; nil when the one network does it itself.
    private let encoder: CoreAINetwork?
    private let networks: [CoreAINetwork]

    /// - Parameter precision: The precision the models must have; nil for whichever they do.
    init(_ plan: FissionPlan, folder: URL, weights: URL? = nil, precision: FissionPrecision?) async throws {
        let shape = plan.model.shape, width = plan.model.encoder.width / plan.model.encoder.heads / 2
        let listening: [CoreAINetwork.Port] = [
            ("mel", [1, Self.frames, EncoderInput.mels]), ("rotary", [2, Self.tokens, width]),
            ("token_mask", [Self.tokens]), ("interpolation", [Self.frames, Self.steps])]
        let features: CoreAINetwork.Port = ("features", [1, Self.frames, plan.model.encoder.depth + 1, 1024])
        var separating: [CoreAINetwork.Port] = [
            ("spectrum", [1, 4 * shape.sources, Spectrogram.frames, Spectrogram.bins]), ("frame_mask", [Self.frames])]
        if shape.refines { separating.append(("pass", [shape.refinementPasses])) }

        let listensForItself = plan.model == .small
        encoder = listensForItself ? nil : try await CoreAINetwork(
            contentsOf: folder.appendingPathComponent("encoder.aimodel"), weightsFolder: weights, inputs: listening, output: features)
        var networks: [CoreAINetwork] = []
        for network in plan.networks {
            networks.append(try await CoreAINetwork(
                contentsOf: folder.appendingPathComponent(network.file + ".aimodel"),
                weightsFolder: weights, inputs: separating + (listensForItself ? listening : [features]),
                output: ("masks", [1, 4 * shape.sources * shape.outputs, Spectrogram.frames, Spectrogram.bins])))
        }
        let scalars = Set((networks + [encoder].compactMap(\.self)).map(\.scalar))
        guard let scalar = scalars.first, scalars.count == 1 else {
            throw FissionError.badWeights("\(folder.lastPathComponent) mixes 16-bit and 32-bit models")
        }
        self.precision = scalar == .float16 ? .half : .full
        if let precision, precision != self.precision {
            throw FissionError.badOption("the models in \(folder.lastPathComponent) calculate in \(self.precision.rawValue) precision; \(precision.rawValue) is \(plan.model.folderName(for: precision))")
        }
        (self.networks, model, passes, ear) = (networks, plan.model, plan.passes, EncoderEar(plan.model.encoder))
    }

    func separate(_ chunk: [[Float]], onPass: @Sendable (Int) throws -> Void) async throws -> [[[Float]]] {
        let length = chunk[0].count, scalar = networks[0].scalar
        var inputs = listening(ear(chunk), as: scalar)
        if let encoder { inputs = ["features": try await encoder(inputs)] }
        let heard = Spectrogram.frames(startingIn: length)
        inputs["frame_mask"] = NDArray((0..<Self.frames).map { $0 < heard ? 1 : 0 }, [Self.frames], as: scalar)
        let full = chunk.map(filled)
        var stems: [[[Float]]] = []
        for (index, network) in networks.enumerated() {
            stems += try await separate(full, with: network, inputs) { try onPass(index * passes + $0) }
        }
        return stems.map { $0.map { Array($0.prefix(length)) } }
    }

    /// What the encoder takes, as arrays of the models' fixed sizes.
    private func listening(_ input: EncoderInput, as scalar: NDArray.ScalarType) -> [String: NDArray] {
        func filled(_ values: [Float], _ count: Int, with rest: Float) -> [Float] { values + [Float](repeating: rest, count: count - values.count) }
        let turns = input.cosines.count / input.steps * Self.steps
        // How much of each step there is in each frame.
        var interpolation = [Float](repeating: 0, count: Self.frames * Self.steps)
        for (frame, position) in input.positions.enumerated() {
            interpolation[frame * Self.steps + position.step] += 1 - position.share
            interpolation[frame * Self.steps + min(position.step + 1, input.steps - 1)] += position.share
        }
        return [
            "mel": NDArray(filled(input.mel, Self.frames * EncoderInput.mels, with: 0), [1, Self.frames, EncoderInput.mels], as: scalar),
            "rotary": NDArray(filled(input.cosines, turns, with: 1) + filled(input.sines, turns, with: 0), [2, Self.tokens, turns / Self.tokens], as: scalar),
            "token_mask": NDArray((0..<Self.tokens).map { $0 < input.steps * EncoderInput.patchesPerStep }),
            "interpolation": NDArray(interpolation, [Self.frames, Self.steps], as: scalar)]
    }

    /// One side of a chunk made up to eight seconds: a nearly full one is mirrored, a short one followed by silence.
    private func filled(_ side: [Float]) -> [Float] {
        let missing = ChunkPlan.length - side.count
        guard missing > 0 else { return side }
        return model.extendsEdges && side.count > ChunkPlan.length / 2
            ? Array(ChunkPlan.mirrored(side, by: missing).dropFirst(missing))
            : side + [Float](repeating: 0, count: missing)
    }

    /// The stems one network makes of a chunk, each `[side][sample]`.
    private func separate(_ mixture: [[Float]], with network: CoreAINetwork, _ inputs: [String: NDArray],
                          onPass: (Int) throws -> Void) async throws -> [[[Float]]] {
        let shape = model.shape
        guard shape.refines else {
            let stems = try await estimate([mixture], with: network, inputs)
            try onPass(1)
            return stems
        }
        let share = 1 / Float(shape.outputs)
        var estimates = [[[Float]]](repeating: mixture.map { vDSP.multiply(share, $0) }, count: shape.outputs)
        for pass in 0..<passes {
            try Task.checkCancellation()
            var inputs = inputs
            inputs["pass"] = NDArray((0..<shape.refinementPasses).map { $0 == min(pass, shape.refinementPasses - 1) ? 1 : 0 }, [shape.refinementPasses], as: network.scalar)
            estimates = try await estimate(estimates, with: network, inputs)
            // What the estimates miss of the mixture is shared out between them.
            for side in mixture.indices {
                let missed = estimates.reduce(mixture[side]) { vDSP.subtract($0, $1[side]) }
                for stem in estimates.indices { estimates[stem][side] = vDSP.add(multiplication: (missed, share), estimates[stem][side]) }
            }
            try onPass(pass + 1)
        }
        return Array(estimates.prefix(shape.stems))
    }

    /// `[source][side][sample]` to `[output][side][sample]`: the network masks the sources' spectrograms, and each output is their sum.
    private func estimate(_ sources: [[[Float]]], with network: CoreAINetwork, _ inputs: [String: NDArray]) async throws -> [[[Float]]] {
        let shape = model.shape, plane = Spectrogram.frames * Spectrogram.bins
        // Real then imaginary, for each side of each source.
        var spectrum = [Float](repeating: 0, count: 4 * sources.count * plane)
        spectrum.withUnsafeMutableBufferPointer { spectrum in
            for (index, side) in sources.joined().enumerated() {
                let real = spectrum.baseAddress! + 2 * index * plane
                transform.forward(ChunkPlan.mirrored(side, by: Spectrogram.size / 2), real: real, imaginary: real + plane)
            }
        }
        var inputs = inputs
        inputs["spectrum"] = NDArray(spectrum, [1, 4 * sources.count, Spectrogram.frames, Spectrogram.bins], as: network.scalar)
        // Every real plane, then every imaginary one: for each output, each source, each side.
        let masks = try await network(inputs).floats, half = masks.count / 2
        return spectrum.withUnsafeMutableBufferPointer { spectrum in
            masks.withUnsafeBufferPointer { masks in
                (0..<shape.outputs).map { output in
                    (0..<2).map { side in
                        var real = [Float](repeating: 0, count: plane), imaginary = real
                        real.withUnsafeMutableBufferPointer { real in
                            imaginary.withUnsafeMutableBufferPointer { imaginary in
                                var sum = DSPSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                                for source in sources.indices {
                                    let from = spectrum.baseAddress! + (4 * source + 2 * side) * plane
                                    let mask = UnsafeMutablePointer(mutating: masks.baseAddress!) + ((output * sources.count + source) * 2 + side) * plane
                                    var a = DSPSplitComplex(realp: from, imagp: from + plane), b = DSPSplitComplex(realp: mask, imagp: mask + half), sofar = sum
                                    vDSP_zvma(&a, 1, &b, 1, &sofar, 1, &sum, 1, vDSP_Length(plane))
                                }
                            }
                        }
                        return transform.inverse(real: real, imaginary: imaginary, frames: Spectrogram.frames, count: ChunkPlan.length)
                    }
                }
            }
        }
    }
}

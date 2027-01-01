//
//  FissionSeparator.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//
//  Meta's Stem Fission on the GPU: a native port of
//  github.com/facebookresearch/stem-fission (MIT; LICENSES/STEM-FISSION-LICENSE.txt).
//

import Foundation

/// Takes songs apart.
///
/// ```swift
/// let separator = try await FissionSeparator(.small, folder: models)
/// let song = try await separator.separate([left, right], sampleRate: 44_100)
/// song["vocals"]      // [left, right]
/// ```
///
/// Songs may be mono or stereo, at any rate; stems come back in stereo, at
/// the song's rate and exactly its length. One song at a time is quickest: two
/// at once share the GPU, and take twice the memory.
public actor FissionSeparator {

    public nonisolated let model: FissionModel
    /// The stems it makes, in the model's order.
    public nonisolated let stems: [String]
    /// Refinement passes over each chunk; 1 for a model that answers once.
    public nonisolated let passes: Int
    /// How many chunks cover each moment.
    public nonisolated let overlap: Int
    /// How finely its networks calculate.
    public nonisolated var precision: FissionPrecision { engine.precision }

    private let networks: [(file: String, stems: [String])]
    let engine: any ChunkSeparating

    /// Loads the model's networks into Core AI.
    ///
    /// The first time a model is loaded on a Mac, macOS fits it to that Mac, which can take a minute
    /// or more; it keeps the result, and later loads take seconds.
    ///
    /// - Parameters:
    ///   - model: Which model.
    ///   - folder: Where its networks are (``FissionModel/fileNames``).
    ///   - options: What to make and how; Meta's own choices unless told otherwise.
    /// - Throws: ``FissionError``.
    @available(macOS 27.0, *)
    public init(_ model: FissionModel, folder: URL, options: FissionOptions = FissionOptions()) async throws {
        let plan = try FissionPlan(model, options)
        self.init(plan, engine: try await CoreAINetworks(plan, folder: folder, precision: options.precision))
    }

    /// Run the bundled FP16 graph with the pinned ArrayPress files.
    public init(_ model: FissionModel, weights: URL, options: FissionOptions = FissionOptions()) async throws {
        let plan = try FissionPlan(model, options)
        let graphs = Bundle.module.resourceURL!.appending(path: "Graphs/\(model.rawValue)")
        let engine = try await CoreAINetworks(plan, folder: graphs, weights: weights, precision: options.precision)
        self.init(plan, engine: engine)
    }

    package init(_ plan: FissionPlan, engine: any ChunkSeparating) {
        (model, stems, passes, overlap, networks) = (plan.model, plan.stems, plan.passes, plan.overlap, plan.networks)
        self.engine = engine
    }

    /// Takes the song in an audio file apart: ``separate(_:sampleRate:progress:)``.
    public func separate(contentsOf url: URL, progress: (@Sendable (Double) -> Void)? = nil) async throws -> FissionStems {
        let (channels, sampleRate) = try AudioFileReader.read(url)
        return try await separate(channels, sampleRate: sampleRate, progress: progress)
    }

    /// Takes a song apart.
    ///
    /// - Parameters:
    ///   - channels: One or two channels of equal length.
    ///   - progress: Called with how much is done, 0 to 1.
    /// - Throws: ``FissionError/badAudio``, or `CancellationError`.
    public func separate(_ channels: [[Float]], sampleRate: Double,
                         progress: (@Sendable (Double) -> Void)? = nil) async throws -> FissionStems {
        guard (1...2).contains(channels.count), let count = channels.first?.count, count > 0,
              channels.allSatisfy({ $0.count == count }), sampleRate >= 1 else { throw FissionError.badAudio }
        let song = channels.count == 2 ? channels : [channels[0], channels[0]]
        let rate = Int(sampleRate.rounded())
        let end = engine.begin()
        defer { end() }
        var found = try await separateAtModelRate(Self.resampled(song, from: rate, to: Spectrogram.sampleRate), progress: progress)
        for (name, stem) in found {
            found[name] = Self.resampled(stem, from: Spectrogram.sampleRate, to: rate).map {
                Array($0.prefix(count)) + [Float](repeating: 0, count: max(0, count - $0.count))
            }
        }
        if let residual = model.residual, stems.contains(residual) {
            found[residual] = song.indices.map { side in
                found.values.reduce(song[side]) { rest, stem in zip(rest, stem[side]).map { $0 - $1 } }
            }
        }
        return FissionStems(stems: stems.map { .init(name: $0, channels: found[$0] ?? []) }, sampleRate: sampleRate)
    }

    private static func resampled(_ channels: [[Float]], from source: Int, to target: Int) -> [[Float]] {
        guard source != target else { return channels }
        let resampler = Resampler.forSongs(from: source, to: target)
        return channels.map { resampler($0) }
    }

    private func separateAtModelRate(_ song: [[Float]], progress: (@Sendable (Double) -> Void)?) async throws -> [String: [[Float]]] {
        let samples = song[0].count
        let plan = ChunkPlan(samples: samples, overlap: overlap, extendsEdges: model.extendsEdges)
        let long = song.map { ChunkPlan.mirrored($0, by: plan.padding) }, end = long[0].count
        let names = networks.flatMap(\.stems)
        var sums = names.map { _ in [[Float]](repeating: [Float](repeating: 0, count: end), count: 2) }
        var weight = [Float](repeating: 0, count: end)
        let perChunk = networks.count * passes, total = plan.starts.count * perChunk

        for (index, start) in plan.starts.enumerated() {
            let stop = min(start + ChunkPlan.length, end), length = stop - start
            let window = ChunkPlan.window(length, isFirst: start == 0, isLast: stop == end, fades: overlap > 1)
            let estimates = try await engine.separate(long.map { Array($0[start..<stop]) }) { done in
                progress?(Double(index * perChunk + done) / Double(total))
                try Task.checkCancellation()
            }
            for (stem, estimate) in estimates.enumerated() {
                for side in 0..<2 {
                    for i in 0..<length { sums[stem][side][start + i] += estimate[side][i] * window[i] }
                }
            }
            for i in 0..<length { weight[start + i] += window[i] }
        }
        let kept = plan.padding..<plan.padding + samples
        return Dictionary(uniqueKeysWithValues: zip(names, sums).map { name, sides in
            (name, sides.map { side in kept.map { side[$0] / weight[$0] } })
        })
    }
}

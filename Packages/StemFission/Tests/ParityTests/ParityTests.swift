//
//  ParityTests.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//
//  Both engines against Meta's own code. Needs the output of Tools/reference.py,
//  and the models: Tools/export_coreai.py's folders, Tools/convert_weights.py's, or both.
//
//      FISSION_MODELS=<folder of stems-fission-*-float16|32> FISSION_WEIGHTS=<folder of stems-fission-*> \
//      FISSION_REFERENCE=<folder> swift test -c release -Xswiftc -enable-testing --filter ParityTests
//

import Foundation
import MLX
import StemFissionMLX
import Testing
@testable import StemFission

private let environment = ProcessInfo.processInfo.environment
private func folder(_ key: String) -> URL? { environment[key].map { URL(fileURLWithPath: $0) } }
private let reference = folder("FISSION_REFERENCE")

/// One way of running a model.
enum Port: String, CaseIterable {
    case coreAI, coreAIFull, mlx, mlxFull

    private var precision: FissionPrecision { self == .coreAI || self == .mlx ? .half : .full }
    private var isMLX: Bool { self == .mlx || self == .mlxFull }

    /// Where its files for `model` are, if they are here.
    func files(_ model: FissionModel) -> URL? {
        let home = isMLX ? folder("FISSION_WEIGHTS")?.appendingPathComponent(model.mlxFolderName)
            : folder("FISSION_MODELS")?.appendingPathComponent(model.folderName(for: precision))
        return home.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }

    func separator(_ model: FissionModel, quality: FissionQuality) async throws -> FissionSeparator? {
        guard let files = files(model) else { return nil }
        let options = FissionOptions(stems: ["vocals"], quality: quality, precision: precision)
        if isMLX { return try FissionSeparator(mlx: model, folder: files, options: options) }
        guard #available(macOS 27.0, *) else { return nil }
        return try await FissionSeparator(model, folder: files, options: options)
    }
}

private func floats(_ file: String) throws -> [Float]? {
    guard let url = reference?.appendingPathComponent(file), FileManager.default.fileExists(atPath: url.path) else { return nil }
    return try Data(contentsOf: url).withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
}

private func halves(_ x: [Float]) -> [[Float]] { [Array(x[..<(x.count / 2)]), Array(x[(x.count / 2)...])] }

extension FissionSeparator {
    /// One chunk, which `separate` would cut up. Between songs MLX keeps every buffer it can, so this counts as a song.
    fileprivate func chunk(_ sides: [[Float]]) async throws -> [[[Float]]] {
        let end = engine.begin()
        defer { end() }
        return try await engine.separate(sides) { _ in }
    }
}

/// How far `x` is from `truth`, in decibels below it.
private func decibels(_ x: [Float], from truth: [Float]) -> Double {
    let signal = truth.reduce(0.0) { $0 + Double($1) * Double($1) }
    let error = zip(x, truth).reduce(0.0) { $0 + pow(Double($1.0) - Double($1.1), 2) }
    return 10 * log10(signal / max(error, 1e-30))
}

@Suite(.serialized) struct ParityTests {

    /// Eight seconds and one pass: `separate` cuts a song this long into chunks, so the engine is asked directly.
    @Test(arguments: Port.allCases, FissionModel.allCases) func chunkMatchesMeta(port: Port, model: FissionModel) async throws {
        guard let truth = try floats("\(model)-chunk.f32"), let chunk = try floats("chunk.f32").map(halves),
              let separator = try await port.separator(model, quality: .medium) else { return }
        let started = Date()
        let stems = try await separator.chunk(chunk)
        let took = Date().timeIntervalSince(started), size = 2 * chunk[0].count
        #expect(stems.count * size == truth.count)
        for (index, name) in try FissionPlan(model, FissionOptions(stems: ["vocals"])).networks.flatMap(\.stems).enumerated() {
            let difference = decibels(stems[index].flatMap { $0 }, from: Array(truth[index * size..<(index + 1) * size]))
            print("\(port) \(model) \(name): \(String(format: "%.1f dB, %.2f s", difference, took))")
            #expect(difference > 45)
        }
    }

    /// Three passes, each starting from the last one's answer.
    @Test(arguments: Port.allCases) func refinementMatchesMeta(port: Port) async throws {
        guard let truth = try floats("large-refined.f32"), let chunk = try floats("chunk.f32").map(halves),
              let separator = try await port.separator(.large, quality: .high) else { return }
        #expect(separator.passes == 3 && separator.overlap == 2)
        let vocals = try await separator.chunk(chunk)[0].flatMap { $0 }
        let difference = decibels(vocals, from: truth)
        print("\(port) large vocals, three passes: \(String(format: "%.1f", difference)) dB")
        #expect(difference > 45)
    }

    /// A whole clip at another rate: resampling, chunking, fades and a short last chunk.
    @Test(arguments: Port.allCases, [FissionModel.small, .dereverb]) func songMatchesMeta(port: Port, model: FissionModel) async throws {
        guard let truth = try floats("\(model)-song-vocals.f32"), let song = try floats("song.f32").map(halves),
              let separator = try await port.separator(model, quality: .medium) else { return }
        let made = try await separator.separate(song, sampleRate: 48_000)
        #expect(made.stems.map(\.name) == ["vocals"])
        let vocals = try #require(made["vocals"])
        #expect(vocals.map(\.count) == song.map(\.count))
        let difference = decibels(vocals.flatMap { $0 }, from: truth)
        print("\(port) \(model), whole clip at 48 kHz: \(String(format: "%.1f", difference)) dB")
        #expect(difference > 45)
    }

    /// A folder does one precision, and says so when asked for the other. The right networks are asked for by shape.
    @available(macOS 27.0, *)
    @Test func wrongFoldersAreRefused() async throws {
        guard let half = Port.coreAI.files(.large), let small = Port.coreAI.files(.small) else { return }
        let vocals = FissionOptions(stems: ["vocals"], precision: .full)
        await #expect { try await FissionSeparator(.large, folder: half, options: vocals) } throws: {
            guard case FissionError.badOption(let why) = $0 else { return false }
            return why.contains("stems-fission-large-float32")
        }
        await #expect(throws: FissionError.fileMissing(small.appendingPathComponent("encoder.aimodel").path)) { try await FissionSeparator(.large, folder: small) }
        let mixed = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: mixed) }
        try FileManager.default.createDirectory(at: mixed, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: mixed.appendingPathComponent("encoder.aimodel"), withDestinationURL: small.appendingPathComponent("separator.aimodel"))
        await #expect { try await FissionSeparator(.dereverb, folder: mixed) } throws: {
            guard case FissionError.badWeights(let why) = $0 else { return false }
            return why.contains("another model's")
        }
    }
}

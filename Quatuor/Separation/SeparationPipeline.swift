import AVFoundation
import StemFission

@MainActor
final class SeparationPipeline {
    static let shared = SeparationPipeline()

    enum Error: LocalizedError {
        case separatorInit(String)
        case inferenceFailed(String)
        case unknownStem(String)
        var errorDescription: String? {
            switch self {
            case .separatorInit(let m): String(localized: "Chargement du modèle échoué : \(m)")
            case .inferenceFailed(let m): String(localized: "Séparation échouée : \(m)")
            case .unknownStem(let n):  String(localized: "Stem inconnu retourné par le modèle : \(n)")
            }
        }
    }

    func run(
        source: LoadedSource, model: SeparationModel,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> SeparationResult {
        guard model.supported() else { throw Error.separatorInit(model.requirement) }
        return try await Self.separate(source: source, model: model, folder: ModelManager.shared.directory(model), progress: progress)
    }

    @concurrent
    private static func separate(
        source: LoadedSource, model: SeparationModel, folder: URL, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> SeparationResult {
        try Task.checkCancellation()
        let separator: FissionSeparator
        do {
            separator = try await FissionSeparator(model == .small ? .small : .large, weights: folder,
                                                    options: .init(quality: .medium, precision: .half))
        } catch {
            throw Error.separatorInit(error.localizedDescription)
        }
        try Task.checkCancellation()
        let raw: FissionStems
        do {
            raw = try await separator.separate(contentsOf: source.url, progress: progress)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw Error.inferenceFailed(error.localizedDescription)
        }
        try Task.checkCancellation()
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Quatuor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        var completed = false
        defer {
            if !completed { try? FileManager.default.removeItem(at: tempDir) }
        }
        var stems: [SeparationResult.Stem] = []
        let format = AVAudioFormat(standardFormatWithSampleRate: raw.sampleRate, channels: 2)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192)!
        for stem in raw.stems {
            let name = stem.name
            guard let kind = StemKind(fromModelKey: name) else {
                throw Error.unknownStem(name)
            }
            let url = tempDir.appendingPathComponent("\(kind.rawValue).wav")
            let channels = stem.channels
            let frames = channels[0].count
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            for offset in stride(from: 0, to: frames, by: Int(buffer.frameCapacity)) {
                try Task.checkCancellation()
                let count = min(frames - offset, Int(buffer.frameCapacity))
                buffer.frameLength = AVAudioFrameCount(count)
                for c in channels.indices {
                    channels[c].withUnsafeBufferPointer { samples in
                        buffer.floatChannelData![c].update(from: samples.baseAddress! + offset, count: count)
                    }
                }
                try file.write(from: buffer)
            }
            let peaks = downsampledPeaks(from: channels, target: 800)
            let peak = peaks.max() ?? 0
            let waveform = peak > 0 ? peaks.map { $0 / peak } : peaks
            stems.append(.init(kind: kind, pcmFileURL: url, waveformPeaks: waveform, peak: peak))
        }

        let ordered = StemKind.allCases.compactMap { kind in
            stems.first { $0.kind == kind }
        }
        try Task.checkCancellation()
        completed = true
        return SeparationResult(source: source, stems: ordered, tempDirectory: tempDir)
    }

    nonisolated private static func downsampledPeaks(from channels: [[Float]], target: Int) -> [Float] {
        let frames = channels[0].count
        let bucketSize = max(1, frames / target)
        var peaks: [Float] = []
        peaks.reserveCapacity(target)

        var i = 0
        while i < frames {
            let end = min(i + bucketSize, frames)
            var maxAbs: Float = 0
            for channel in channels {
                for f in i..<end {
                    let s = abs(channel[f])
                    if s > maxAbs { maxAbs = s }
                }
            }
            peaks.append(maxAbs)
            i = end
        }
        return peaks
    }
}

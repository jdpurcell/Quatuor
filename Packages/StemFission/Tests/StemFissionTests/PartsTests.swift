//
//  PartsTests.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//
//  The parts that need no models.
//

import Foundation
import Testing
@testable import StemFission

struct PartsTests {

    static func noise(_ count: Int, seed: UInt64 = 1) -> [Float] {
        var state = seed
        return (0..<count).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Float(Int32(truncatingIfNeeded: state >> 32)) / Float(Int32.max) * 0.5
        }
    }

    // MARK: Spectrograms

    @Test func spectrumComesBackAsItWent() {
        let count = 20_000, x = Self.noise(count), transform = Spectrogram.transform()
        let wide = ChunkPlan.mirrored(x, by: Spectrogram.size / 2), frames = transform.frames(in: wide.count)
        #expect(frames == count / 441 + 1)
        var real = [Float](repeating: 0, count: frames * transform.bins), imaginary = real
        transform.forward(wide, real: &real, imaginary: &imaginary)
        let back = transform.inverse(real: real, imaginary: imaginary, frames: frames, count: count)
        #expect(back.count == count)
        #expect(zip(x, back).allSatisfy { abs($0 - $1) < 1e-5 })
    }

    /// Every bin of two frames, against the sum the transform is short for.
    @Test func spectrumIsTheSumItStandsFor() {
        let size = 64, hop = 24, x = Self.noise(size + hop), transform = ShortTimeTransform(size: size, hop: hop)
        var real = [Float](repeating: 0, count: 2 * transform.bins), imaginary = real
        transform.forward(x, real: &real, imaginary: &imaginary)
        for frame in 0..<2 {
            for bin in 0..<transform.bins {
                var (re, im) = (0.0, 0.0)
                for n in 0..<size {
                    let turn = 2 * Double.pi * Double(n) / Double(size)
                    let value = Double(x[frame * hop + n]) * (0.5 - 0.5 * cos(turn))
                    re += value * cos(turn * Double(bin))
                    im -= value * sin(turn * Double(bin))
                }
                #expect(abs(Double(real[frame * transform.bins + bin]) - re) < 1e-5)
                #expect(abs(Double(imaginary[frame * transform.bins + bin]) - im) < 1e-5)
            }
        }
    }

    // MARK: Chunks

    @Test func mirroringLeavesOutTheEdgeItself() {
        #expect(ChunkPlan.mirrored([1, 2, 3, 4], by: 2) == [3, 2, 1, 2, 3, 4, 3, 2])
    }

    @Test(arguments: [1, 2, 3, 4, 16], [true, false]) func everyMomentIsCovered(overlap: Int, extends: Bool) {
        for samples in [1, 1000, ChunkPlan.length, ChunkPlan.length + 1, 3_000_001] {
            let plan = ChunkPlan(samples: samples, overlap: overlap, extendsEdges: extends)
            let end = samples + 2 * plan.padding
            var weight = [Float](repeating: 0, count: end)
            for start in plan.starts {
                let stop = min(start + ChunkPlan.length, end)
                let window = ChunkPlan.window(stop - start, isFirst: start == 0, isLast: stop == end, fades: overlap > 1)
                for i in window.indices { weight[start + i] += window[i] }
            }
            #expect(weight[plan.padding..<plan.padding + samples].allSatisfy { $0 > 0 }, "\(samples)")
        }
    }

    @Test func windowsFadeOnlyInsideTheSong() {
        let middle = ChunkPlan.window(ChunkPlan.length, isFirst: false, isLast: false)
        #expect(middle.first == 0 && middle.last == 0 && middle[ChunkPlan.length / 2] == 1)
        #expect(ChunkPlan.window(ChunkPlan.length, isFirst: true, isLast: true).allSatisfy { $0 == 1 })
    }

    // MARK: Resampling

    @Test(arguments: [(48_000, 44_100), (44_100, 48_000), (96_000, 44_100), (22_050, 44_100)]) func resamplingKeepsATone(from: Int, to: Int) {
        func tone(_ rate: Int) -> [Float] { (0..<rate).map { Float(sin(2 * Double.pi * 440 * Double($0) / Double(rate))) } }
        let out = Resampler.forSongs(from: from, to: to)(tone(from))
        #expect(out.count == to)
        #expect(zip(out, tone(to)).dropFirst(500).dropLast(500).allSatisfy { abs($0 - $1) < 1e-3 })
    }

    @Test(arguments: [1, 2, 159, 160, 161, 1000]) func resamplingRoundsLengthsUp(count: Int) {
        #expect(Resampler.forSongs(from: 48_000, to: 44_100)(Self.noise(count)).count == (147 * count + 159) / 160)
        #expect(Resampler.forEncoder()(Self.noise(count)).count == (80 * count + 146) / 147)
    }

    // MARK: What the encoder hears

    @Test func melScaleGoesThereAndBack() {
        for hertz in [0.0, 440, 999, 1000, 5000, 12_000] { #expect(abs(MelFilters.hertz(MelFilters.mel(hertz)) - hertz) < 1e-6) }
        #expect(abs(MelFilters.mel(1000) - 15) < 1e-12)
    }

    @Test func encoderInputLastsAsLongAsTheAudio() {
        let ear = EncoderEar(FissionModel.small.encoder)
        for (samples, steps, frames) in [(ChunkPlan.length, 200, 800), (ChunkPlan.length / 2, 100, 400), (1, 1, 1), (50_000, 28, 114)] {
            let side = Self.noise(samples), input = ear([side, side])
            #expect(input.steps == steps)
            #expect(input.mel.count == 4 * steps * 128)
            #expect(input.cosines.count == 8 * steps * 32 && input.sines.count == input.cosines.count)
            #expect(input.positions.count == frames)
            #expect(input.positions.allSatisfy { (0..<steps).contains($0.step) && (0..<1).contains($0.share) })
        }
    }

    @Test func dereverbHearsTheLouderSide() {
        let loud = Self.noise(50_000), quiet = Self.noise(50_000, seed: 2).map { $0 / 10 }
        let (one, both) = (EncoderEar(FissionModel.dereverb.encoder), EncoderEar(FissionModel.large.encoder))
        #expect(one([loud, quiet]).mel == one([loud, loud]).mel)
        #expect(one([quiet, loud]).mel == one([loud, loud]).mel)
        #expect(both([loud, quiet]).mel == both([quiet, loud]).mel)
        #expect(both([loud, quiet]).mel != both([loud, loud]).mel)
    }

    // MARK: Choices

    @Test func onlyTheNetworksNeededRun() throws {
        func files(_ model: FissionModel, _ stems: [String]) throws -> [String] { try FissionPlan(model, FissionOptions(stems: stems)).networks.map(\.file) }
        #expect(try files(.large, ["vocals"]) == ["vocals"])
        #expect(try files(.large, ["bass", "vocals"]) == ["vocals", "bass"])
        #expect(try files(.large, ["other"]) == ["vocals", "drums", "bass"])
        #expect(try files(.small, ["bass"]) == ["separator"])
        #expect(try files(.dereverb, ["reverb"]) == ["vocals"])
    }

    @Test func leftOutChoicesAreMetas() throws {
        for (model, passes, overlap) in [(FissionModel.small, 1, 2), (.large, 3, 4), (.dereverb, 1, 4)] {
            let plan = try FissionPlan(model, FissionOptions())
            #expect(plan.passes == passes && plan.overlap == overlap && plan.stems == model.stems)
        }
        let plan = try FissionPlan(.large, FissionOptions(quality: .highest, passes: 5, overlap: 3))
        #expect(plan.passes == 5 && plan.overlap == 3)
    }

    @Test func foldersSayWhatIsInThem() {
        #expect(FissionModel.allCases.map { $0.folderName() } == ["stems-fission-small-float16", "stems-fission-large-float16", "stems-fission-dereverb-float16"])
        #expect(FissionModel.large.folderName(for: .full) == "stems-fission-large-float32")
        #expect(FissionModel.small.fileNames == ["separator.aimodel"])
        #expect(FissionModel.large.fileNames == ["encoder.aimodel", "vocals.aimodel", "drums.aimodel", "bass.aimodel"])
        #expect(FissionModel.dereverb.fileNames == ["encoder.aimodel", "vocals.aimodel"])
    }

    @available(macOS 27.0, *)
    @Test func badRequestsAreRefused() async {
        let nowhere = URL(fileURLWithPath: "/nonexistent")
        await #expect(throws: FissionError.unknownStem("piano", known: FissionModel.large.stems)) {
            try await FissionSeparator(.large, folder: nowhere, options: FissionOptions(stems: ["piano"]))
        }
        for options in [FissionOptions(stems: []), FissionOptions(passes: 0), FissionOptions(passes: 13), FissionOptions(overlap: 0), FissionOptions(overlap: 17)] {
            await #expect { try await FissionSeparator(.large, folder: nowhere, options: options) } throws: {
                if case FissionError.badOption = $0 { true } else { false }
            }
        }
        await #expect(throws: FissionError.fileMissing("/nonexistent/encoder.aimodel")) { try await FissionSeparator(.large, folder: nowhere) }
        await #expect(throws: FissionError.fileMissing("/nonexistent/separator.aimodel")) { try await FissionSeparator(.small, folder: nowhere) }
    }
}

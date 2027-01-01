//
//  SongTests.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//
//  Everything around the networks, with an engine that gives each chunk back
//  as it came: the song has to come out as it went in.
//

import Foundation
import Synchronization
import Testing
@testable import StemFission

/// Every network's stems are the chunk itself, times a share.
private final class Echo: ChunkSeparating {
    let precision = FissionPrecision.half
    let plan: FissionPlan
    let share: Float
    let ended = Mutex(0)

    init(_ plan: FissionPlan, share: Float = 1) { (self.plan, self.share) = (plan, share) }

    func separate(_ chunk: [[Float]], onPass: @Sendable (Int) throws -> Void) async throws -> [[[Float]]] {
        #expect(chunk.count == 2 && chunk[0].count <= ChunkPlan.length)
        for pass in 1...plan.networks.count * plan.passes { try onPass(pass) }
        return plan.networks.flatMap(\.stems).map { _ in chunk.map { $0.map { $0 * share } } }
    }

    func begin() -> @Sendable () -> Void { { self.ended.withLock { $0 += 1 } } }
}

struct SongTests {

    private static func song(_ count: Int) -> [[Float]] { [PartsTests.noise(count), PartsTests.noise(count, seed: 9)] }

    @Test(arguments: FissionModel.allCases, [1, 5000, ChunkPlan.length, ChunkPlan.length * 5 / 2 + 77])
    func songsComeBackWhole(model: FissionModel, count: Int) async throws {
        let plan = try FissionPlan(model, FissionOptions(quality: .medium)), song = Self.song(count)
        let made = try await FissionSeparator(plan, engine: Echo(plan)).separate(song, sampleRate: 44_100)
        #expect(made.stems.map(\.name) == model.stems)
        let vocals = try #require(made["vocals"])
        for side in 0..<2 { #expect(vocals[side].count == count && zip(vocals[side], song[side]).allSatisfy { abs($0 - $1) < 1e-5 }) }
    }

    @Test func theRestIsTheSongMinusTheOthers() async throws {
        let plan = try FissionPlan(.large, FissionOptions(quality: .medium)), song = Self.song(400_000)
        let made = try await FissionSeparator(plan, engine: Echo(plan, share: 0.25)).separate(song, sampleRate: 44_100)
        let other = try #require(made["other"])
        #expect(zip(other[1], song[1]).allSatisfy { abs($0 - $1 / 4) < 1e-5 })
    }

    @Test func otherRatesAndMonoKeepTheirLength() async throws {
        let plan = try FissionPlan(.small, FissionOptions()), rate = 48_000.0
        let tone = (0..<100_001).map { Float(sin(2 * Double.pi * 440 * Double($0) / rate)) }
        let made = try await FissionSeparator(plan, engine: Echo(plan)).separate([tone], sampleRate: rate)
        #expect(made.sampleRate == rate)
        for side in try #require(made["bass"]) {
            #expect(side.count == tone.count)
            #expect(zip(side, tone).dropFirst(500).dropLast(500).allSatisfy { abs($0 - $1) < 1e-3 })
        }
    }

    @Test func progressReachesTheEndAndNeverGoesBack() async throws {
        let plan = try FissionPlan(.large, FissionOptions(stems: ["vocals", "bass"], quality: .high)), echo = Echo(plan)
        let seen = Mutex<[Double]>([])
        _ = try await FissionSeparator(plan, engine: echo).separate(Self.song(700_000), sampleRate: 44_100) { done in seen.withLock { $0.append(done) } }
        let values = seen.withLock { $0 }
        let chunks = ChunkPlan(samples: 700_000, overlap: 2, extendsEdges: true).starts.count
        #expect(values.count == chunks * 2 * 3)
        #expect(values.last == 1 && zip(values, values.dropFirst()).allSatisfy { $0 < $1 })
        #expect(echo.ended.withLock { $0 } == 1)
    }

    @Test func cancellingStopsAtTheNextPass() async throws {
        let plan = try FissionPlan(.small, FissionOptions()), echo = Echo(plan)
        let separator = FissionSeparator(plan, engine: echo), song = Self.song(2_000_000)
        let work = Task {
            try await separator.separate(song, sampleRate: 44_100) { _ in withUnsafeCurrentTask { $0?.cancel() } }
        }
        await #expect(throws: CancellationError.self) { try await work.value }
        #expect(echo.ended.withLock { $0 } == 1, "the engine still hears that the song is over")
    }

    @Test func badAudioIsRefused() async throws {
        let plan = try FissionPlan(.small, FissionOptions()), separator = FissionSeparator(plan, engine: Echo(plan))
        for channels in [[], [[]], [[1], [1, 2]], [[1], [1], [1]]] as [[[Float]]] {
            await #expect(throws: FissionError.badAudio) { try await separator.separate(channels, sampleRate: 44_100) }
        }
    }
}

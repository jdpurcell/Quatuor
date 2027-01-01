//
//  Spectrogram.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//

/// The spectrogram the separators work on: its sizes, and the audio that goes into one.
package enum Spectrogram {

    package static let sampleRate = 44_100
    package static let size = 2048
    package static let hop = 441
    package static let bins = size / 2 + 1
    /// The frames of a whole chunk.
    static let frames = ChunkPlan.length / hop + 1

    static func transform() -> ShortTimeTransform { ShortTimeTransform(size: size, hop: hop) }

    /// How many frames start within `samples`.
    package static func frames(startingIn samples: Int) -> Int { (samples + hop - 1) / hop }
}

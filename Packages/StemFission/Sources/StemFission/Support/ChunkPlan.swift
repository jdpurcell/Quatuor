//
//  ChunkPlan.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//
//  How a song is cut into overlapping chunks and faded back together.
//

/// Where the chunks of a song start, and how far it is mirrored past its ends.
package struct ChunkPlan: Equatable {

    /// Eight seconds.
    package static let length = 8 * Spectrogram.sampleRate
    /// The fade at each end of a chunk.
    static let fade = length / 10

    /// Samples of mirrored song before and after it.
    let padding: Int
    /// The first sample of each chunk, in the mirrored song.
    let starts: [Int]

    /// - Parameters:
    ///   - samples: The song's length.
    ///   - overlap: How many chunks cover each moment.
    ///   - extendsEdges: Mirrors the song past its ends, so they too are covered in full.
    init(samples: Int, overlap: Int, extendsEdges: Bool) {
        let hop = Self.length / overlap, margin = Self.length - hop
        padding = extendsEdges && samples > 2 * margin ? margin : 0
        if extendsEdges {
            starts = Array(stride(from: 0, to: padding + samples, by: hop))
        } else {
            let last = max(0, samples - Self.length)
            starts = Array(stride(from: 0, to: last, by: hop)) + [last]
        }
    }

    /// A chunk's weight at each of its samples: it fades in and out, except where the song begins and ends,
    /// and not at all when chunks do not overlap.
    static func window(_ length: Int, isFirst: Bool, isLast: Bool, fades: Bool = true) -> [Float] {
        var window = [Float](repeating: 1, count: length)
        guard fades else { return window }
        let step = 1 / Float(fade - 1)
        if !isFirst { for i in 0..<min(fade, length) { window[i] = Float(i) * step } }
        if !isLast { for i in 0..<min(fade, length) { window[length - 1 - i] = Float(i) * step } }
        return window
    }

    /// `samples` with `count` more before and after, mirrored about its first and last.
    package static func mirrored(_ samples: [Float], by count: Int) -> [Float] {
        guard count > 0 else { return samples }
        let last = samples.count - 1
        return (1...count).reversed().map { samples[$0] } + samples + (1...count).map { samples[last - $0] }
    }
}

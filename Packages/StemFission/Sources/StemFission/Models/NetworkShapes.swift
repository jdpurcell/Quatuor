//
//  NetworkShapes.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//

/// The size of the network that listens.
package struct EncoderShape: Sendable {
    package let width: Int
    package let depth: Int
    package var heads = 16
    /// Hears the louder channel rather than the mean of both.
    package let hearsLoudestChannel: Bool
}

/// The size of a network that separates.
package struct SeparatorShape: Sendable {
    package let stems: Int
    package let width: Int
    package let heads: Int
    /// How many tokens stand for the frequencies of one frame.
    package let bands: Int
    package let spectralWidth: Int
    package let spectralHeads: Int
    /// Passes with an embedding of their own; 0 for a network that answers once.
    package let refinementPasses: Int
    /// Whether it keeps an estimate of its stem and of everything else, and goes over them again.
    package var refines: Bool { refinementPasses > 0 }
    /// How many estimates it works on.
    package var sources: Int { refines ? outputs : 1 }
    /// How many it answers with.
    package var outputs: Int { refines ? stems + 1 : stems }
    /// How much each layer thins out time.
    package let strides: [Int]
    package let hasConvolution: Bool
    package let hasValueGain: Bool
    package let hasBandBias: Bool
}

//
//  FissionStems.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//

/// A song, taken apart.
public struct FissionStems: Sendable {
    /// One stem: its name, and its left and right channels.
    public struct Stem: Sendable {
        public let name: String
        public let channels: [[Float]]
    }

    /// The stems asked for, in the model's order.
    public let stems: [Stem]
    /// The rate of the song that went in.
    public let sampleRate: Double

    /// The channels of the stem called `name`.
    public subscript(_ name: String) -> [[Float]]? { stems.first { $0.name == name }?.channels }
}

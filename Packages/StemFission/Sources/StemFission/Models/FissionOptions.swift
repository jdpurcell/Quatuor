//
//  FissionOptions.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//

/// Everything about a run that can be chosen. Nil is Meta's own choice for the model.
public struct FissionOptions: Sendable, Equatable {
    /// Only these stems. The large model has a network for each, so fewer are quicker; its
    /// `other` is the song minus the rest, and needs them all.
    public var stems: [String]?
    /// How much work to do, which sets ``passes`` and ``overlap``.
    public var quality: FissionQuality?
    /// Refinement passes over each chunk, instead of the quality's. Only the large model
    /// refines; it was trained for three, and more repeat the third.
    public var passes: Int?
    /// How many chunks cover each moment, instead of the quality's: 1 has no fades between chunks.
    public var overlap: Int?
    /// How finely to calculate. A folder of Core AI models does one or the other
    /// (``FissionModel/folderName(for:)``): nil is whichever it does, and asking for the other is an error.
    public var precision: FissionPrecision?

    public init(stems: [String]? = nil, quality: FissionQuality? = nil, passes: Int? = nil, overlap: Int? = nil,
                precision: FissionPrecision? = nil) {
        self.stems = stems
        self.quality = quality
        self.passes = passes
        self.overlap = overlap
        self.precision = precision
    }

    /// The passes that can be asked for.
    public static let passRange = 1...12
    /// The overlaps that can be asked for.
    public static let overlapRange = 1...16
}

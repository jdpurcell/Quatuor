//
//  FissionModel+Facts.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//
//  What Meta's `models.py` says of each model.
//

extension FissionModel {

    /// The stems it makes, in order.
    public var stems: [String] {
        switch self {
        case .small, .large: ["vocals", "drums", "bass", "other"]
        case .dereverb: ["vocals", "reverb"]
        }
    }

    /// The quality Meta runs it at unless told otherwise.
    public var defaultQuality: FissionQuality { self == .small ? .medium : .highest }

    /// Whether it refines its answer in passes, so that `high` differs from `medium`.
    public var refines: Bool { shape.refines }

    /// The folder its Core AI models come in: one for each precision.
    public func folderName(for precision: FissionPrecision = .half) -> String {
        "stems-fission-\(rawValue)-\(precision == .half ? "float16" : "float32")"
    }

    /// The models that folder holds. The small model's one network listens for itself.
    public var fileNames: [String] { ((self == .small ? [] : ["encoder"]) + networks.map(\.file)).map { $0 + ".aimodel" } }

    /// The stem that is the song minus the others, rather than a network's own answer.
    package var residual: String? {
        switch self {
        case .small: nil
        case .large: "other"
        case .dereverb: "reverb"
        }
    }

    /// Its networks: each file, and the stems that come out of it in order.
    package var networks: [(file: String, stems: [String])] {
        switch self {
        case .small: [("separator", ["drums", "bass", "other", "vocals"])]
        case .large: [("vocals", ["vocals"]), ("drums", ["drums"]), ("bass", ["bass"])]
        case .dereverb: [("vocals", ["vocals"])]
        }
    }

    /// Whether a song is mirrored past both ends before it is cut up.
    package var extendsEdges: Bool { self != .dereverb }

    package var encoder: EncoderShape {
        switch self {
        case .small: EncoderShape(width: 1024, depth: 24, hearsLoudestChannel: false)
        case .large: EncoderShape(width: 1280, depth: 32, hearsLoudestChannel: false)
        case .dereverb: EncoderShape(width: 1280, depth: 32, hearsLoudestChannel: true)
        }
    }

    package var shape: SeparatorShape {
        switch self {
        case .small:
            SeparatorShape(stems: 4, width: 384, heads: 6, bands: 128, spectralWidth: 128, spectralHeads: 4,
                           refinementPasses: 0, strides: [1, 2, 4, 8, 8, 4, 2, 1], hasConvolution: true,
                           hasValueGain: true, hasBandBias: false)
        case .large:
            SeparatorShape(stems: 1, width: 512, heads: 8, bands: 256, spectralWidth: 192, spectralHeads: 8,
                           refinementPasses: 3, strides: Array(repeating: 1, count: 8), hasConvolution: false,
                           hasValueGain: false, hasBandBias: false)
        case .dereverb:
            SeparatorShape(stems: 1, width: 512, heads: 8, bands: 256, spectralWidth: 192, spectralHeads: 8,
                           refinementPasses: 0, strides: Array(repeating: 1, count: 8), hasConvolution: false,
                           hasValueGain: true, hasBandBias: true)
        }
    }
}

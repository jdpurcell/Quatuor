//
//  FissionError.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//

import Foundation

/// Why a song could not be separated.
public enum FissionError: LocalizedError, Equatable {
    /// A model file is not where it should be.
    case fileMissing(String)
    /// A model file is damaged, or belongs to another model.
    case badWeights(String)
    /// The model does not make this stem.
    case unknownStem(String, known: [String])
    /// A choice that cannot be made.
    case badOption(String)
    /// The audio has no samples, or not one or two equal channels.
    case badAudio

    public var errorDescription: String? {
        switch self {
        case .fileMissing(let path): "no model file at \(path)"
        case .badWeights(let why): "the model file cannot be used: \(why)"
        case .unknownStem(let name, let known): "there is no \(name) stem: the model makes \(known.joined(separator: ", "))"
        case .badOption(let why): why
        case .badAudio: "the audio is empty, or is not mono or stereo"
        }
    }
}

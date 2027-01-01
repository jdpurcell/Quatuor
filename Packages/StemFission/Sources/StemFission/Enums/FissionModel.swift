//
//  FissionModel.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//

/// One of Meta's released Stem Fission models.
public enum FissionModel: String, CaseIterable, Sendable {
    /// `v1-Small`, 444M parameters: four stems, together, quickly.
    case small
    /// `v1-Large`, 1034M parameters: four stems, a network for each.
    case large
    /// `dereverb-v1-Large`, 909M parameters: the reverb off an isolated vocal.
    case dereverb
}

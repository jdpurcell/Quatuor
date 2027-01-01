//
//  FissionPrecision.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//

/// How finely the networks calculate. The spectrograms are always in full.
public enum FissionPrecision: String, CaseIterable, Sendable {
    /// 16-bit floats, as the weights are stored.
    case half
    /// 32-bit floats: more memory, and slower, for a difference far below hearing.
    case full
}

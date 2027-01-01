//
//  FissionQuality.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//

/// How much work goes into each moment of a song.
public enum FissionQuality: String, CaseIterable, Sendable {
    /// One pass, every moment covered twice.
    case medium
    /// Three passes in the large model, every moment covered twice.
    case high
    /// Three passes in the large model, every moment covered four times.
    case highest
}

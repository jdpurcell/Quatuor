//
//  FissionQuality+Work.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//

extension FissionQuality {
    /// Refinement passes over each chunk, in the model that refines.
    var passes: Int { self == .medium ? 1 : 3 }
    /// How many chunks cover each moment.
    var overlap: Int { self == .highest ? 4 : 2 }
}

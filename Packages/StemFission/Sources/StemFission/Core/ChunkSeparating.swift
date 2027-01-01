//
//  ChunkSeparating.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//

/// What runs the networks: Core AI here, MLX in `StemFissionMLX`.
package protocol ChunkSeparating: Sendable {

    /// How finely the networks calculate.
    var precision: FissionPrecision { get }

    /// One chunk of up to eight seconds: every network's stems, in order, each `[side][sample]`.
    ///
    /// - Parameter onPass: Called after each pass of each network, with how many that makes.
    func separate(_ chunk: [[Float]], onPass: @Sendable (Int) throws -> Void) async throws -> [[[Float]]]

    /// Called before a song. What it returns is called after it.
    func begin() -> @Sendable () -> Void
}

extension ChunkSeparating {
    package func begin() -> @Sendable () -> Void { {} }
}

//
//  FissionPlan.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//

/// ``FissionOptions`` checked against a model, with every choice made.
package struct FissionPlan: Sendable {

    package let model: FissionModel
    /// The stems to make, in the model's order.
    package let stems: [String]
    package let passes: Int
    package let overlap: Int
    /// The networks that have to run to make them.
    package let networks: [(file: String, stems: [String])]

    /// - Throws: ``FissionError``.
    package init(_ model: FissionModel, _ options: FissionOptions) throws {
        let wanted = options.stems ?? model.stems, quality = options.quality ?? model.defaultQuality
        if let unknown = wanted.first(where: { !model.stems.contains($0) }) {
            throw FissionError.unknownStem(unknown, known: model.stems)
        }
        let passes = options.passes ?? quality.passes, overlap = options.overlap ?? quality.overlap
        guard !wanted.isEmpty else { throw FissionError.badOption("no stems were asked for") }
        for (name, value, range) in [("passes", passes, FissionOptions.passRange), ("overlap", overlap, FissionOptions.overlapRange)]
        where !range.contains(value) {
            throw FissionError.badOption("\(name) is \(range.lowerBound) to \(range.upperBound)")
        }
        self.model = model
        self.stems = model.stems.filter(wanted.contains)
        self.passes = model.refines ? passes : 1
        self.overlap = overlap
        networks = model.networks.filter { network in
            model.residual.map(wanted.contains) == true || network.stems.contains(where: wanted.contains)
        }
    }
}

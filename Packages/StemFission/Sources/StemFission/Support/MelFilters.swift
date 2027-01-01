//
//  MelFilters.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//

import Foundation

/// The Slaney mel scale, and the filters that sum a spectrum into it.
enum MelFilters {

    private static let linearStep = 200.0 / 3, bend = 1000.0, logStep = log(6.4) / 27

    static func mel(_ hertz: Double) -> Double {
        hertz < bend ? hertz / linearStep : bend / linearStep + log(hertz / bend) / logStep
    }

    static func hertz(_ mel: Double) -> Double {
        let bendMel = bend / linearStep
        return mel < bendMel ? mel * linearStep : bend * exp(logStep * (mel - bendMel))
    }

    /// Triangles of equal area, `[bins, mels]` row by row.
    static func filters(bins: Int, mels: Int, sampleRate: Double) -> [Float] {
        let top = mel(sampleRate / 2)
        let points = (0..<mels + 2).map { hertz(top * Double($0) / Double(mels + 1)) }
        return (0..<bins).flatMap { bin in
            let frequency = sampleRate / 2 * Double(bin) / Double(bins - 1)
            return (0..<mels).map { m in
                let rise = (frequency - points[m]) / (points[m + 1] - points[m])
                let fall = (points[m + 2] - frequency) / (points[m + 2] - points[m + 1])
                return Float(max(0, min(rise, fall)) * 2 / (points[m + 2] - points[m]))
            }
        }
    }
}

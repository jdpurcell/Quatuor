//
//  ShortTimeTransform.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//
//  Spectrograms and the way back, on the CPU.
//

import Accelerate

/// Short-time Fourier transforms as PyTorch does them, with a periodic Hann window.
///
/// A spectrogram is two planes, real and imaginary, each `[frames, bins]` row by row.
/// `@unchecked` for vDSP's setups: they never change once made, and may be used from several threads.
final class ShortTimeTransform: @unchecked Sendable {

    let size: Int
    let hop: Int
    let bins: Int
    private let window: [Float]
    private let there: vDSP_DFT_Setup
    private let back: vDSP_DFT_Setup

    /// - Parameter size: A power of two.
    init(size: Int, hop: Int) {
        (self.size, self.hop, bins) = (size, hop, size / 2 + 1)
        window = (0..<size).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(size))) }
        guard let there = vDSP_DFT_zrop_CreateSetup(nil, vDSP_Length(size), .FORWARD),
              let back = vDSP_DFT_zrop_CreateSetup(there, vDSP_Length(size), .INVERSE) else {
            preconditionFailure("vDSP has no transform of \(size)")
        }
        (self.there, self.back) = (there, back)
    }

    deinit {
        vDSP_DFT_DestroySetup(back)
        vDSP_DFT_DestroySetup(there)
    }

    /// The frames that fit in `count` samples.
    func frames(in count: Int) -> Int { (count - size) / hop + 1 }

    /// Writes the spectrogram of `samples`, from the first on; pad them first.
    func forward(_ samples: [Float], real: UnsafeMutablePointer<Float>, imaginary: UnsafeMutablePointer<Float>) {
        let half = size / 2
        var windowed = [Float](repeating: 0, count: size)
        var even = [Float](repeating: 0, count: half), odd = even
        samples.withUnsafeBufferPointer { samples in
            for frame in 0..<frames(in: samples.count) {
                vDSP_vmul(samples.baseAddress! + frame * hop, 1, window, 1, &windowed, 1, vDSP_Length(size))
                for i in 0..<half { (even[i], odd[i]) = (windowed[2 * i], windowed[2 * i + 1]) }
                let (re, im) = (real + frame * bins, imaginary + frame * bins)
                vDSP_DFT_Execute(there, even, odd, re, im)
                // vDSP answers with twice the transform, and the last bin in the first one's imaginary part.
                re[half] = im[0]
                im[0] = 0
                im[half] = 0
                var scale: Float = 0.5
                vDSP_vsmul(re, 1, &scale, re, 1, vDSP_Length(bins))
                vDSP_vsmul(im, 1, &scale, im, 1, vDSP_Length(bins))
            }
        }
    }

    /// `count` samples back from the spectrogram of a signal that had half a window more before and after it.
    func inverse(real: UnsafePointer<Float>, imaginary: UnsafePointer<Float>, frames: Int, count: Int) -> [Float] {
        let half = size / 2, total = (frames - 1) * hop + size
        precondition(half + count <= total)
        let scaled = vDSP.divide(window, Float(size)), squared = vDSP.square(window)
        var sum = [Float](repeating: 0, count: total), weight = sum
        var packed = [Float](repeating: 0, count: half), even = packed, odd = packed
        var piece = [Float](repeating: 0, count: size)
        for frame in 0..<frames {
            let (re, im) = (real + frame * bins, imaginary + frame * bins)
            packed.withUnsafeMutableBufferPointer { $0.baseAddress!.update(from: im, count: half) }
            packed[0] = re[half]
            vDSP_DFT_Execute(back, re, packed, &even, &odd)
            for i in 0..<half { (piece[2 * i], piece[2 * i + 1]) = (even[i], odd[i]) }
            sum.withUnsafeMutableBufferPointer {
                let at = $0.baseAddress! + frame * hop
                vDSP_vma(piece, 1, scaled, 1, at, 1, at, 1, vDSP_Length(size))
            }
            weight.withUnsafeMutableBufferPointer {
                let at = $0.baseAddress! + frame * hop
                vDSP_vadd(squared, 1, at, 1, at, 1, vDSP_Length(size))
            }
        }
        return vDSP.divide(sum[half..<half + count], weight[half..<half + count])
    }
}

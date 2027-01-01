//
//  AudioFileReader.swift
//  StemFission
//
//  Created by David Sherlock on 2026.
//

import AVFoundation

/// Reads anything AVFoundation decodes.
enum AudioFileReader {

    /// The first two channels (or the only one), and the rate.
    static func read(_ url: URL) throws -> (channels: [[Float]], sampleRate: Double) {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        // Spare room: a read into a buffer of exactly the file's length can stop short of the end of 32-bit float mono files.
        guard file.length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length) + 4096) else {
            throw FissionError.badAudio
        }
        try file.read(into: buffer)
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { throw FissionError.badAudio }
        let channels = (0..<min(2, Int(format.channelCount))).map {
            Array(UnsafeBufferPointer(start: data[$0], count: Int(buffer.frameLength)))
        }
        return (channels, format.sampleRate)
    }
}

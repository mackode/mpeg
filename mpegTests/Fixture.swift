//
//  Fixture.swift
//  mpegTests
//
//  Created by Mackode - Bartlomiej Makowski on 26/11/2026.
//  Copyright © 2026 pl.mackode. All rights reserved.
//

import Foundation
@testable import mpeg

/**
 The test video `Fixtures/test.mpg` and facts about it.

 Generated with ffmpeg (see README.md): 46 frames of 128x72 video at 25 fps,
 encoded with B-frames (2) and a GOP of 12 frames, and 1.84 s of stereo MP2
 audio at 44.1 kHz with a 441 Hz tone on the left and an 882 Hz tone on the
 right channel. The height is not a multiple of 16 and the stream ends with
 B-frames.

 The expected hashes and samples were taken from the output of the pl_mpeg C
 reference decoder.
 */
enum Fixture {
    static let width = 128
    static let height = 72
    static let lumaWidth = 128
    static let lumaHeight = 80
    static let framerate = 25.0
    static let frameCount = 46
    static let gopSize = 12
    static let samplerate = 44100
    static let audioFrameCount = 71
    static let duration = 1.6
    static let videoStartTime = 0.54

    static let videoPacketCount = 28
    static let videoBytes = 56828
    static let audioPacketCount = 11
    static let audioBytes = 22256

    /**
     FNV-1a hash over the Y, Cb and Cr planes of all frames.
     */
    static let videoHash: UInt64 = 0xac527d543a5858c7

    /**
     FNV-1a hash of the Y plane of selected frames.
     */
    static let lumaHashes: [Int: UInt64] = [
        0: 0x68bbe10f1b9c66a2,
        1: 0x32909150d7b19325,
        2: 0x0195a0063a5b2b1e,
        3: 0xf3a1f19c76d739ae,
        10: 0x898b2766888193ba,
        24: 0xcbe019ad31fd85f5,
        45: 0x3dbe58a93e4db340,
    ]

    /**
     Selected samples by index into the interleaved samples of all frames.
     */
    static let samples: [Int: Float] = [
        0: -0.0,
        1: -0.0,
        1000: 0.11321377754211426,
        1001: 0.0805470272898674,
        50000: 0.11397525668144226,
        50001: 0.08187969774007797,
        81000: 0.1130031943321228,
        81001: 0.08039344847202301,
    ]

    /**
     Sum of the squares of all interleaved samples.
     */
    static let sumOfSquares = 1174.2532527802844

    static var url: URL {
        if let url = Bundle(for: BundleToken.self).url(forResource: "test", withExtension: "mpg") {
            return url
        }
        return URL(fileURLWithPath: #file)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures")
            .appendingPathComponent("test.mpg")
    }

    static func data() throws -> Data {
        return try Data(contentsOf: self.url)
    }

    /**
     The payload of all packets of the given type, i.e. the elementary stream.
     */
    static func elementaryStream(type: UInt8) throws -> [UInt8] {
        let demuxer = Demuxer(buffer: Buffer(data: try self.data()))
        var bytes = [UInt8]()
        while let packet = demuxer.decode() {
            if packet.type == type {
                bytes += packet.data
            }
        }
        return bytes
    }

    /**
     A buffer containing the elementary stream of the given type. The buffer
     keeps all data, so it can be rewound.
     */
    static func elementaryStreamBuffer(type: UInt8) throws -> Buffer {
        let buffer = Buffer.forAppending()
        buffer.write(try self.elementaryStream(type: type))
        buffer.signalEnd()
        return buffer
    }
}

private final class BundleToken {}

/**
 64 bit FNV-1a hash
 */
struct FNV1a {
    private(set) var value: UInt64 = 0xcbf29ce484222325

    mutating func add(_ pointer: UnsafePointer<UInt8>, count: Int) {
        for i in 0..<count {
            self.value ^= UInt64(pointer[i])
            self.value = self.value &* 0x100000001b3
        }
    }

    mutating func add(_ plane: Plane) {
        self.add(plane.data, count: plane.width * plane.height)
    }

    mutating func add(_ frame: Frame) {
        self.add(frame.y)
        self.add(frame.cb)
        self.add(frame.cr)
    }

    static func hash(_ plane: Plane) -> UInt64 {
        var hash = FNV1a()
        hash.add(plane)
        return hash.value
    }
}

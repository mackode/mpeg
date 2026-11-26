//
//  AudioDecoderTests.swift
//  mpegTests
//
//  Created by Mackode - Bartlomiej Makowski on 26/11/2026.
//  Copyright © 2026 pl.mackode. All rights reserved.
//

import XCTest
@testable import mpeg

class AudioDecoderTests: XCTestCase {

    func testReadsFrameHeader() throws {
        let decoder = AudioDecoder(buffer: try Fixture.elementaryStreamBuffer(type: PacketTypes.audio1))

        XCTAssertTrue(decoder.hasHeader)
        XCTAssertEqual(decoder.samplerate, Fixture.samplerate)
    }

    func testDecodesAllFramesLikeTheReferenceDecoder() throws {
        let decoder = AudioDecoder(buffer: try Fixture.elementaryStreamBuffer(type: PacketTypes.audio1))

        var interleaved = [Float]()
        var count = 0
        while let samples = decoder.decode() {
            XCTAssertEqual(samples.count, Samples.perFrame)
            XCTAssertEqual(samples.left.count, Samples.perFrame)
            XCTAssertEqual(samples.right.count, Samples.perFrame)
            XCTAssertEqual(samples.time, Double(count * Samples.perFrame) / Double(Fixture.samplerate), accuracy: 0.000001)

            interleaved += samples.interleaved
            count += 1
        }

        XCTAssertEqual(count, Fixture.audioFrameCount)
        XCTAssertTrue(decoder.hasEnded)

        for (index, expected) in Fixture.samples {
            XCTAssertEqual(interleaved[index], expected, accuracy: 0.000001, "Sample \(index)")
        }

        let sumOfSquares = interleaved.reduce(0.0) { $0 + Double($1) * Double($1) }
        XCTAssertEqual(sumOfSquares, Fixture.sumOfSquares, accuracy: 0.001)
    }

    func testChannelsCarryTheirTones() throws {
        let decoder = AudioDecoder(buffer: try Fixture.elementaryStreamBuffer(type: PacketTypes.audio1))

        var left = [Float]()
        var right = [Float]()
        while let samples = decoder.decode() {
            left += samples.left
            right += samples.right
        }

        // Skip the encoder delay at the start and measure one second
        let window = 10_000..<(10_000 + Fixture.samplerate)
        XCTAssertEqual(AudioDecoderTests.frequency(of: Array(left[window]), samplerate: Fixture.samplerate), 441, accuracy: 5)
        XCTAssertEqual(AudioDecoderTests.frequency(of: Array(right[window]), samplerate: Fixture.samplerate), 882, accuracy: 5)

        let peak = left[window].map { abs($0) }.max() ?? 0
        XCTAssertGreaterThan(peak, 0.1)
        XCTAssertLessThan(peak, 1.0)
    }

    func testRewindStartsOver() throws {
        let decoder = AudioDecoder(buffer: try Fixture.elementaryStreamBuffer(type: PacketTypes.audio1))

        let first = try XCTUnwrap(decoder.decode())
        XCTAssertNotNil(decoder.decode())

        decoder.rewind()
        XCTAssertEqual(decoder.time, 0)

        // The synthesis filter keeps its state, so only compare the time
        let again = try XCTUnwrap(decoder.decode())
        XCTAssertEqual(again.time, first.time)
    }

    func testInterleavesChannels() {
        let samples = Samples(time: 0, count: 2, left: [1, 2], right: [-1, -2])
        XCTAssertEqual(samples.interleaved, [1, -1, 2, -2])
    }

    func testIgnoresDataWithoutFrameSync() {
        let decoder = AudioDecoder(buffer: Buffer(data: Data(repeating: 0x12, count: 4096)))

        XCTAssertFalse(decoder.hasHeader)
        XCTAssertEqual(decoder.samplerate, 0)
        XCTAssertNil(decoder.decode())
    }

    /**
     Estimates the frequency of a tone by counting rising zero crossings.
     */
    private static func frequency(of samples: [Float], samplerate: Int) -> Double {
        var crossings = 0
        for i in 1..<samples.count where samples[i - 1] < 0 && samples[i] >= 0 {
            crossings += 1
        }
        return Double(crossings) * Double(samplerate) / Double(samples.count)
    }

}

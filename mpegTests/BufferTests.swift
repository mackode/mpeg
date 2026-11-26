//
//  BufferTests.swift
//  mpegTests
//
//  Created by Mackode - Bartlomiej Makowski on 26/11/2026.
//  Copyright © 2026 pl.mackode. All rights reserved.
//

import XCTest
@testable import mpeg

class BufferTests: XCTestCase {

    func testReadsBitsAcrossByteBoundaries() {
        let buffer = Buffer(data: Data([0b1011_0011, 0b0101_1100, 0xFF]))

        XCTAssertEqual(buffer.read(3), 0b101)
        XCTAssertEqual(buffer.read(7), 0b1001101)
        XCTAssertEqual(buffer.readBit(), 0)
        XCTAssertEqual(buffer.read(5), 0b11100)
        XCTAssertEqual(buffer.bitIndex, 16)
        XCTAssertEqual(buffer.read(8), 0xFF)
        XCTAssertEqual(buffer.remaining, 0)
    }

    func testReadingPastTheEndReturnsZeroAndEnds() {
        let buffer = Buffer(data: Data([0xFF]))

        XCTAssertTrue(buffer.has(8))
        XCTAssertFalse(buffer.has(9))
        XCTAssertTrue(buffer.hasEnded)
        XCTAssertEqual(buffer.read(16), 0)
        XCTAssertEqual(buffer.readBit(), 1)
    }

    func testAlignsAndSkipsBytes() {
        let buffer = Buffer(data: Data([0xFF, 0x00, 0x00, 0x00, 0x12]))

        XCTAssertEqual(buffer.read(1), 1)
        XCTAssertEqual(buffer.skipBytes(0xFF), 0)
        XCTAssertEqual(buffer.bitIndex, 8)
        XCTAssertEqual(buffer.skipBytes(0x00), 3)
        XCTAssertEqual(buffer.read(8), 0x12)
    }

    func testFindsStartCodes() {
        let buffer = Buffer(data: Data([
            0x00, 0x00, 0x01, 0xB3, 0xAA,
            0x00, 0x00, 0x01, 0x00, 0x11,
            0x22, 0x33, 0x44, 0x55
        ]))

        XCTAssertEqual(buffer.nextStartCode(), 0xB3)
        XCTAssertEqual(buffer.bitIndex, 4 * 8)

        XCTAssertEqual(buffer.hasStartCode(code: 0x00), 0x00)
        XCTAssertEqual(buffer.bitIndex, 4 * 8, "Checking for a start code must not move the read position")
        XCTAssertNil(buffer.hasStartCode(code: 0xB8))

        XCTAssertEqual(buffer.findStartCode(code: 0x00), 0x00)
        XCTAssertEqual(buffer.bitIndex, 9 * 8)
        XCTAssertNil(buffer.nextStartCode())
    }

    func testPeekNonZeroKeepsReadPosition() {
        let buffer = Buffer(data: Data([0x00, 0x00, 0x01]))

        XCTAssertFalse(buffer.peekNonZero(16))
        XCTAssertTrue(buffer.peekNonZero(24))
        XCTAssertEqual(buffer.bitIndex, 0)
        XCTAssertFalse(buffer.peekNonZero(32))
    }

    func testReadsVariableLengthCodes() {
        // 1 -> 7, 01 -> 3, 00 -> -2
        let table = [
            VLC(1 << 1, 0), VLC(0, 7),
            VLC(0, -2), VLC(0, 3)
        ]
        // 1 01 00 1
        let buffer = Buffer(data: Data([0b1010_0100]))

        XCTAssertEqual(buffer.readVLC(VLCTable(table)), 7)
        XCTAssertEqual(buffer.readVLC(VLCTable(table)), 3)
        XCTAssertEqual(buffer.readVLC(VLCTable(table)), -2)
        XCTAssertEqual(buffer.readVLC(VLCTable(table)), 7)
    }

    func testFixedMemoryCanNotBeWrittenTo() {
        let buffer = Buffer(data: Data([1, 2]))

        XCTAssertEqual(buffer.write([3, 4]), 0)
        XCTAssertEqual(buffer.size, 2)
    }

    func testFixedMemorySeeksAndTells() {
        let buffer = Buffer(data: Data([1, 2, 3, 4]))

        buffer.seek(to: 2)
        XCTAssertEqual(buffer.tell(), 2)
        XCTAssertEqual(buffer.read(8), 3)

        buffer.rewind()
        XCTAssertEqual(buffer.read(8), 1)
    }

    func testRingBufferGrowsAndDiscardsReadData() {
        let buffer = Buffer(capacity: 4)
        buffer.write([1, 2, 3])
        XCTAssertEqual(buffer.read(8), 1)

        buffer.write([4, 5, 6, 7, 8, 9])
        XCTAssertEqual(buffer.length, 8, "The byte read already is discarded")
        XCTAssertGreaterThanOrEqual(buffer.capacity, 8)

        var values = [Int]()
        while buffer.has(8) {
            values.append(buffer.read(8))
        }
        XCTAssertEqual(values, [2, 3, 4, 5, 6, 7, 8, 9])
        XCTAssertFalse(buffer.hasEnded, "More data may still be written")
    }

    func testRingBufferCanOnlyBeRewound() {
        let buffer = Buffer(capacity: 16)
        buffer.write([1, 2, 3, 4])

        buffer.seek(to: 2)
        XCTAssertEqual(buffer.read(8), 1)

        buffer.rewind()
        XCTAssertEqual(buffer.length, 0, "Rewinding a ring buffer drops its data")
    }

    func testSignaledEndSurvivesDiscardingReadData() {
        let buffer = Buffer(capacity: 16)
        buffer.write([1, 2, 3, 4])
        buffer.signalEnd()

        XCTAssertEqual(buffer.read(16), 0x0102)
        buffer.discardReadBytes()
        XCTAssertEqual(buffer.read(16), 0x0304)

        XCTAssertFalse(buffer.has(8))
        XCTAssertTrue(buffer.hasEnded)

        buffer.write([5])
        XCTAssertFalse(buffer.hasEnded, "Writing more data clears the end")
        XCTAssertEqual(buffer.read(8), 5)
    }

    func testAppendingBufferKeepsDataForSeeking() {
        let buffer = Buffer.forAppending(initialCapacity: 2)
        buffer.write([1, 2, 3])
        XCTAssertEqual(buffer.read(24), 0x010203)

        buffer.write([4])
        buffer.seek(to: 1)
        XCTAssertEqual(buffer.read(24), 0x020304)
        XCTAssertEqual(buffer.size, 4)
    }

    func testLoadCallbackProvidesDataOnDemand() {
        let chunks: [[UInt8]] = [[1, 2], [3], [4, 5, 6]]
        var next = 0

        let buffer = Buffer(capacity: 2)
        buffer.loadCallback = { buffer in
            if next < chunks.count {
                buffer.write(chunks[next])
                next += 1
            } else {
                buffer.signalEnd()
            }
        }

        var values = [Int]()
        while buffer.has(8) {
            values.append(buffer.read(8))
        }
        XCTAssertEqual(values, [1, 2, 3, 4, 5, 6])
        XCTAssertTrue(buffer.hasEnded)
    }

    func testStreamsFileInChunks() throws {
        let bytes = (0..<300_000).map { UInt8(truncatingIfNeeded: $0 % 251) }
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("buffer-test-\(UUID().uuidString).bin")
        try Data(bytes).write(to: url)
        defer {
            try? FileManager.default.removeItem(at: url)
        }

        let buffer = try XCTUnwrap(Buffer.streaming(url: url, capacity: 1024))
        XCTAssertEqual(buffer.size, bytes.count)

        let start = (0..<5000).map { _ in UInt8(buffer.read(8)) }
        XCTAssertEqual(start, Array(bytes[0..<5000]))
        XCTAssertEqual(buffer.tell(), 5000)

        buffer.seek(to: 200_000)
        XCTAssertEqual(buffer.tell(), 200_000)
        XCTAssertEqual(buffer.read(8), Int(bytes[200_000]))
        XCTAssertEqual(buffer.tell(), 200_001)

        var rest = [UInt8]()
        while buffer.has(8) {
            rest.append(UInt8(buffer.read(8)))
        }
        XCTAssertEqual(rest, Array(bytes[200_001...]))
        XCTAssertTrue(buffer.hasEnded)

        // Seeking after the end has been reached starts reading again
        buffer.rewind()
        XCTAssertFalse(buffer.hasEnded)
        XCTAssertEqual(buffer.read(16), Int(bytes[0]) << 8 | Int(bytes[1]))
    }

    func testStreamingAMissingFileFails() {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("missing-\(UUID().uuidString).mpg")
        XCTAssertNil(Buffer.streaming(url: url))
    }

}

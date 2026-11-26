//
//  VideoDecoderTests.swift
//  mpegTests
//
//  Created by Mackode - Bartlomiej Makowski on 26/11/2026.
//  Copyright © 2026 pl.mackode. All rights reserved.
//

import XCTest
@testable import mpeg

class VideoDecoderTests: XCTestCase {

    func testReadsSequenceHeader() throws {
        let decoder = VideoDecoder(buffer: try Fixture.elementaryStreamBuffer(type: PacketTypes.video))

        XCTAssertTrue(decoder.hasHeader)
        XCTAssertEqual(decoder.displayWidth, Fixture.width)
        XCTAssertEqual(decoder.displayHeight, Fixture.height)
        XCTAssertEqual(decoder.framerate, Fixture.framerate)
        XCTAssertEqual(decoder.pixelAspectRatio, 1.0)
    }

    func testDecodesAllFramesLikeTheReferenceDecoder() throws {
        let decoder = VideoDecoder(buffer: try Fixture.elementaryStreamBuffer(type: PacketTypes.video))

        var hash = FNV1a()
        var count = 0
        while let frame = decoder.decode() {
            XCTAssertEqual(frame.time, Double(count) / Fixture.framerate, accuracy: 0.000001)
            XCTAssertEqual(frame.width, Fixture.width)
            XCTAssertEqual(frame.height, Fixture.height)
            XCTAssertEqual(frame.y.width, Fixture.lumaWidth)
            XCTAssertEqual(frame.y.height, Fixture.lumaHeight)
            XCTAssertEqual(frame.cb.width, Fixture.lumaWidth / 2)
            XCTAssertEqual(frame.cr.height, Fixture.lumaHeight / 2)

            if let expected = Fixture.lumaHashes[count] {
                XCTAssertEqual(FNV1a.hash(frame.y), expected, "Frame \(count)")
            }
            hash.add(frame)
            count += 1
        }

        // The stream ends with B-frames, the last (reference) frame must
        // still be returned
        XCTAssertEqual(count, Fixture.frameCount)
        XCTAssertEqual(hash.value, Fixture.videoHash)
        XCTAssertTrue(decoder.hasEnded)
        XCTAssertNil(decoder.decode())
    }

    func testDecodesStreamWrittenInSmallChunks() throws {
        let stream = try Fixture.elementaryStream(type: PacketTypes.video)
        let buffer = Buffer(capacity: 256)
        var offset = 0
        buffer.loadCallback = { buffer in
            if offset < stream.count {
                let end = min(offset + 100, stream.count)
                buffer.write(Array(stream[offset..<end]))
                offset = end
            } else {
                buffer.signalEnd()
            }
        }

        let decoder = VideoDecoder(buffer: buffer)
        var hash = FNV1a()
        var count = 0
        while let frame = decoder.decode() {
            hash.add(frame)
            count += 1
        }

        XCTAssertEqual(count, Fixture.frameCount)
        XCTAssertEqual(hash.value, Fixture.videoHash)
    }

    func testRewindStartsOver() throws {
        let decoder = VideoDecoder(buffer: try Fixture.elementaryStreamBuffer(type: PacketTypes.video))

        for _ in 0..<5 {
            XCTAssertNotNil(decoder.decode())
        }
        XCTAssertEqual(decoder.time, 5 / Fixture.framerate, accuracy: 0.000001)

        decoder.rewind()
        XCTAssertEqual(decoder.time, 0)

        let frame = try XCTUnwrap(decoder.decode())
        XCTAssertEqual(frame.time, 0)
        XCTAssertEqual(FNV1a.hash(frame.y), Fixture.lumaHashes[0])
    }

    func testNoDelayReturnsFramesInDecodingOrder() throws {
        let decoder = VideoDecoder(buffer: try Fixture.elementaryStreamBuffer(type: PacketTypes.video))
        decoder.noDelay = true

        // The first picture is an intra frame and returned right away
        let frame = try XCTUnwrap(decoder.decode())
        XCTAssertEqual(FNV1a.hash(frame.y), Fixture.lumaHashes[0])
    }

    func testWaitsForSequenceHeader() {
        let buffer = Buffer(capacity: 1024)
        let decoder = VideoDecoder(buffer: buffer)

        XCTAssertFalse(decoder.hasHeader)
        XCTAssertEqual(decoder.displayWidth, 0)
        XCTAssertNil(decoder.decode())

        buffer.write([0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00])
        XCTAssertFalse(decoder.hasHeader)
    }

}

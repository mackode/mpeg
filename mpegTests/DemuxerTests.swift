//
//  DemuxerTests.swift
//  mpegTests
//
//  Created by Mackode - Bartlomiej Makowski on 26/11/2026.
//  Copyright © 2026 pl.mackode. All rights reserved.
//

import XCTest
@testable import mpeg

class DemuxerTests: XCTestCase {

    func testReadsPackAndSystemHeaders() throws {
        let demuxer = Demuxer(buffer: Buffer(data: try Fixture.data()))

        XCTAssertTrue(demuxer.hasHeaders)
        XCTAssertEqual(demuxer.numVideoStreams, 1)
        XCTAssertEqual(demuxer.numAudioStreams, 1)
    }

    func testDemuxesAllPackets() throws {
        let demuxer = Demuxer(buffer: Buffer(data: try Fixture.data()))

        var videoPackets = 0
        var videoBytes = 0
        var audioPackets = 0
        var audioBytes = 0
        while let packet = demuxer.decode() {
            switch packet.type {
            case PacketTypes.video:
                videoPackets += 1
                videoBytes += packet.length
                if let pts = packet.pts {
                    // Packets are in decoding order, so with B-frames the
                    // PTS are not increasing monotonically
                    XCTAssertGreaterThanOrEqual(pts, Fixture.videoStartTime)
                    XCTAssertLessThanOrEqual(pts, Fixture.videoStartTime + Fixture.duration)
                }
            case PacketTypes.audio1:
                audioPackets += 1
                audioBytes += packet.length
            default:
                XCTFail("Unexpected packet type \(packet.type)")
            }
        }

        XCTAssertTrue(demuxer.hasEnded)
        XCTAssertEqual(videoPackets, Fixture.videoPacketCount)
        XCTAssertEqual(videoBytes, Fixture.videoBytes)
        XCTAssertEqual(audioPackets, Fixture.audioPacketCount)
        XCTAssertEqual(audioBytes, Fixture.audioBytes)
    }

    func testFirstPacketsStartWithElementaryStreamHeaders() throws {
        let video = try Fixture.elementaryStream(type: PacketTypes.video)
        XCTAssertEqual(Array(video[0..<4]), [0x00, 0x00, 0x01, VideoStartCodes.sequence])

        let audio = try Fixture.elementaryStream(type: PacketTypes.audio1)
        XCTAssertEqual(audio[0], 0xFF)
        XCTAssertEqual(audio[1] & 0xFE, 0xFC, "MPEG-1 Layer II frame sync")
    }

    func testDemuxesStreamWrittenInSmallChunks() throws {
        let data = [UInt8](try Fixture.data())
        let buffer = Buffer(capacity: 1024)
        var offset = 0
        buffer.loadCallback = { buffer in
            if offset < data.count {
                let end = min(offset + 1000, data.count)
                buffer.write(Array(data[offset..<end]))
                offset = end
            } else {
                buffer.signalEnd()
            }
        }

        // A packet is only returned once it was written completely, until
        // then decode() returns nil
        let demuxer = Demuxer(buffer: buffer)
        var video = [UInt8]()
        while !demuxer.hasEnded {
            if let packet = demuxer.decode(), packet.type == PacketTypes.video {
                video += packet.data
            }
        }

        XCTAssertEqual(video, try Fixture.elementaryStream(type: PacketTypes.video))
    }

    func testFindsStartTimeAndDuration() throws {
        let demuxer = Demuxer(buffer: Buffer(data: try Fixture.data()))

        XCTAssertEqual(try XCTUnwrap(demuxer.startTime(type: PacketTypes.video)), Fixture.videoStartTime, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(demuxer.duration(type: PacketTypes.video)), Fixture.duration, accuracy: 0.0001)

        // Looking up the times does not change the read position
        let packet = try XCTUnwrap(demuxer.decode())
        XCTAssertEqual(packet.type, PacketTypes.video)
    }

    func testProbeCountsStreams() throws {
        let demuxer = Demuxer(buffer: Buffer(data: try Fixture.data()))

        XCTAssertTrue(demuxer.probe(size: 64 * 1024))
        XCTAssertEqual(demuxer.numVideoStreams, 1)
        XCTAssertEqual(demuxer.numAudioStreams, 1)
    }

    func testSeeksToIntraFramePacket() throws {
        let demuxer = Demuxer(buffer: Buffer(data: try Fixture.data()))
        let startTime = try XCTUnwrap(demuxer.startTime(type: PacketTypes.video))

        let packet = try XCTUnwrap(demuxer.seek(to: 1.0, type: PacketTypes.video, forceIntra: true))
        let pts = try XCTUnwrap(packet.pts)

        // The last intra frame before 1 s is frame 24 (0.96 s)
        XCTAssertEqual(pts - startTime, 0.96, accuracy: 0.0001)
        XCTAssertTrue(DemuxerTests.containsIntraPicture(packet.data))
    }

    func testDoesNotFindHeadersInOtherData() {
        let demuxer = Demuxer(buffer: Buffer(data: Data(repeating: 0x47, count: 4096)))

        XCTAssertFalse(demuxer.hasHeaders)
        XCTAssertEqual(demuxer.numVideoStreams, 0)
        XCTAssertNil(demuxer.decode())
    }

    private static func containsIntraPicture(_ data: [UInt8]) -> Bool {
        var i = 0
        while i + 6 < data.count {
            if data[i] == 0x00 && data[i + 1] == 0x00 && data[i + 2] == 0x01 && data[i + 3] == VideoStartCodes.picture {
                return Int((data[i + 5] >> 3) & 0x07) == PictureTypes.intra
            }
            i += 1
        }
        return false
    }

}

//
//  PlayerTests.swift
//  mpegTests
//
//  Created by Mackode - Bartlomiej Makowski on 26/11/2026.
//  Copyright © 2026 pl.mackode. All rights reserved.
//

import XCTest
@testable import mpeg

class PlayerTests: XCTestCase {

    func testReportsStreamProperties() throws {
        let player = try XCTUnwrap(Player(url: Fixture.url))

        XCTAssertTrue(player.hasHeaders)
        XCTAssertEqual(player.numVideoStreams, 1)
        XCTAssertEqual(player.numAudioStreams, 1)
        XCTAssertEqual(player.width, Fixture.width)
        XCTAssertEqual(player.height, Fixture.height)
        XCTAssertEqual(player.framerate, Fixture.framerate)
        XCTAssertEqual(player.pixelAspectRatio, 1.0)
        XCTAssertEqual(player.displayAspectRatio, 128.0 / 72.0, accuracy: 0.0001)
        XCTAssertEqual(player.samplerate, Fixture.samplerate)
        XCTAssertEqual(try XCTUnwrap(player.duration), Fixture.duration, accuracy: 0.0001)
        XCTAssertTrue(player.probe(size: 1024 * 1024))
    }

    func testDecodesVideoFrameByFrame() throws {
        let player = try XCTUnwrap(Player(url: Fixture.url))
        player.isAudioEnabled = false

        var hash = FNV1a()
        var count = 0
        while let frame = player.decodeVideo() {
            XCTAssertEqual(player.time, frame.time)
            hash.add(frame)
            count += 1
        }

        XCTAssertEqual(count, Fixture.frameCount)
        XCTAssertEqual(hash.value, Fixture.videoHash)
        XCTAssertTrue(player.hasEnded)
    }

    func testDecodesAudioFrameByFrame() throws {
        let player = try XCTUnwrap(Player(url: Fixture.url))
        player.isVideoEnabled = false

        var count = 0
        while player.decodeAudio() != nil {
            count += 1
        }

        XCTAssertEqual(count, Fixture.audioFrameCount)
        XCTAssertTrue(player.hasEnded)
    }

    func testMemoryAndStreamingSourcesDecodeTheSame() throws {
        let streaming = try XCTUnwrap(Player(url: Fixture.url))
        let memory = Player(data: try Fixture.data())

        for player in [streaming, memory] {
            player.isAudioEnabled = false
            var hash = FNV1a()
            while let frame = player.decodeVideo() {
                hash.add(frame)
            }
            XCTAssertEqual(hash.value, Fixture.videoHash)
        }
    }

    func testDecodeTickDecodesUpToTheCurrentTime() throws {
        let player = try XCTUnwrap(Player(url: Fixture.url))
        player.audioLeadTime = 0.2

        var frameTimes = [Double]()
        var sampleTimes = [Double]()
        player.onVideoFrame = { _, frame in
            frameTimes.append(frame.time)
        }
        player.onAudioSamples = { _, samples in
            sampleTimes.append(samples.time)
        }

        player.decode(tick: 0.5)

        XCTAssertEqual(player.time, 0.5, accuracy: 0.000001)
        // Frames up to 0.5 s and audio up to 0.5 s + lead time
        XCTAssertEqual(frameTimes.count, 13)
        XCTAssertEqual(frameTimes.last ?? 0, 0.48, accuracy: 0.000001)
        XCTAssertGreaterThanOrEqual(sampleTimes.last ?? 0, 0.6)
        XCTAssertLessThan(sampleTimes.last ?? 0, 0.7)

        while !player.hasEnded {
            player.decode(tick: 1.0 / 60.0)
        }

        XCTAssertEqual(frameTimes.count, Fixture.frameCount)
        XCTAssertEqual(sampleTimes.count, Fixture.audioFrameCount)
        XCTAssertEqual(frameTimes, frameTimes.sorted())
        XCTAssertEqual(sampleTimes, sampleTimes.sorted())
    }

    func testDisabledStreamsAreNotDecoded() throws {
        let player = try XCTUnwrap(Player(url: Fixture.url))
        player.isAudioEnabled = false
        XCTAssertFalse(player.isAudioEnabled)

        var frames = 0
        player.onVideoFrame = { _, _ in
            frames += 1
        }
        player.onAudioSamples = { _, _ in
            XCTFail("Audio is disabled")
        }

        player.decode(tick: 1.0)
        XCTAssertEqual(frames, 25)
        XCTAssertNil(player.decodeAudio())
    }

    func testLoopsBackToTheBeginning() throws {
        let player = try XCTUnwrap(Player(url: Fixture.url))
        player.loop = true

        var frames = 0
        player.onVideoFrame = { _, _ in
            frames += 1
        }
        player.onAudioSamples = { _, _ in }

        for _ in 0..<300 {
            player.decode(tick: 1.0 / 60.0)
        }

        XCTAssertFalse(player.hasEnded)
        XCTAssertGreaterThan(frames, 2 * Fixture.frameCount)
        XCTAssertLessThan(player.time, 2.0)
    }

    func testRewindStartsOver() throws {
        let player = try XCTUnwrap(Player(url: Fixture.url))
        player.isAudioEnabled = false

        for _ in 0..<10 {
            XCTAssertNotNil(player.decodeVideo())
        }

        player.rewind()
        XCTAssertEqual(player.time, 0)

        let frame = try XCTUnwrap(player.decodeVideo())
        XCTAssertEqual(frame.time, 0)
        XCTAssertEqual(FNV1a.hash(frame.y), Fixture.lumaHashes[0])
    }

    func testSeeksExactlyToFrame() throws {
        let player = try XCTUnwrap(Player(url: Fixture.url))
        player.audioLeadTime = 0.2

        var frames = [(time: Double, hash: UInt64)]()
        player.onVideoFrame = { _, frame in
            frames.append((frame.time, FNV1a.hash(frame.y)))
        }
        var sampleTimes = [Double]()
        player.onAudioSamples = { _, samples in
            sampleTimes.append(samples.time)
        }

        XCTAssertTrue(player.seek(to: 0.4, exact: true))

        XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(frames.first?.time ?? 0, 0.4, accuracy: 0.000001)
        XCTAssertEqual(frames.first?.hash, Fixture.lumaHashes[10])
        XCTAssertEqual(player.time, 0.4, accuracy: 0.000001)

        // Audio is synced up to the lead time after seeking
        XCTAssertGreaterThan(sampleTimes.count, 0)
        XCTAssertGreaterThan(sampleTimes.first ?? 0, 0.4)
        XCTAssertGreaterThanOrEqual(sampleTimes.last ?? 0, 0.6 - 1152.0 / 44100.0)

        // Decoding continues from the seek position
        player.decode(tick: 0.1)
        XCTAssertEqual(frames.last?.time ?? 0, 0.48, accuracy: 0.000001)
    }

    func testExactSeekingMatchesSequentialDecoding() throws {
        let player = try XCTUnwrap(Player(url: Fixture.url))
        player.isAudioEnabled = false

        var hashes = [UInt64]()
        while let frame = player.decodeVideo() {
            hashes.append(FNV1a.hash(frame.y))
        }

        for time in [1.3, 0.2, 1.56, 0.0, 0.96] {
            let frame = try XCTUnwrap(player.seekFrame(to: time, exact: true), "Seek to \(time)")
            let index = Int((frame.time * Fixture.framerate).rounded())

            XCTAssertGreaterThanOrEqual(frame.time, time - 0.000001)
            XCTAssertLessThan(frame.time, time + 1 / Fixture.framerate)
            XCTAssertEqual(FNV1a.hash(frame.y), hashes[index], "Seek to \(time)")
            XCTAssertFalse(player.hasEnded)
        }
    }

    func testSeeksToPreviousIntraFrame() throws {
        let player = try XCTUnwrap(Player(url: Fixture.url))
        player.isAudioEnabled = false

        // The intra frames are at 0, 0.48, 0.96 and 1.44 s
        let frame = try XCTUnwrap(player.seekFrame(to: 1.0, exact: false))
        XCTAssertEqual(frame.time, 0.96, accuracy: 0.000001)
        XCTAssertEqual(FNV1a.hash(frame.y), Fixture.lumaHashes[24])

        let first = try XCTUnwrap(player.seekFrame(to: 0, exact: false))
        XCTAssertEqual(first.time, 0)
        XCTAssertEqual(FNV1a.hash(first.y), Fixture.lumaHashes[0])
    }

    func testRejectsInvalidData() {
        let player = Player(data: Data(repeating: 0, count: 10_000))

        XCTAssertFalse(player.hasHeaders)
        XCTAssertEqual(player.width, 0)
        XCTAssertEqual(player.samplerate, 0)
        XCTAssertNil(player.decodeVideo())
        XCTAssertFalse(player.seek(to: 1, exact: false))
    }

    func testOpeningAMissingFileFails() {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("missing-\(UUID().uuidString).mpg")
        XCTAssertNil(Player(url: url))
    }

}

//
//  Player.swift
//  mpeg
//
//  Created by Mackode - Bartlomiej Makowski on 26/11/2026.
//  Copyright © 2026 pl.mackode. All rights reserved.
//

import Foundation

/**
 High-level interface combining the demuxer with the video and audio
 decoders.

 There are two ways to decode:
 1. Call `decode(tick:)` with the time elapsed since the last call. It decodes
    everything needed and calls `onVideoFrame` and `onAudioSamples` any number
    of times.
 2. Call `decodeVideo()` and `decodeAudio()` to decode exactly one frame of
    video or audio at a time. Synchronizing both streams is then up to you.
    If you only want to decode one of the streams, disable the other.

 A player is not thread safe - all calls have to be made from the same thread
 or serial queue.
 */
final class Player {
    let demuxer: Demuxer

    /**
     Current internal time in seconds.
     */
    private(set) var time: Double = 0.0

    /**
     Whether the source has ended. Always false if looping is enabled.
     */
    private(set) var hasEnded: Bool = false

    /**
     Whether to start over when the end is reached. Default false.
     */
    var loop: Bool = false

    /**
     Time in seconds in which audio samples are decoded in advance (or behind)
     the video decode time. Typically this should be set to the duration of
     the buffer of the audio API used for output.
     */
    var audioLeadTime: Double = 0.0

    /**
     Called with every frame decoded by `decode(tick:)` and `seek(to:exact:)`.
     The frame is only valid during the call. If no callback is set, video
     data is not decoded.
     */
    var onVideoFrame: ((Player, Frame) -> Void)?

    /**
     Called with all samples decoded by `decode(tick:)` and `seek(to:exact:)`.
     If no callback is set, audio data is not decoded.
     */
    var onAudioSamples: ((Player, Samples) -> Void)?

    private var hasDecoders: Bool = false

    private var videoEnabled: Bool = true
    private var videoPacketType: UInt8? = nil
    private var videoBuffer: Buffer? = nil
    private(set) var videoDecoder: VideoDecoder? = nil

    private var audioEnabled: Bool = true
    private var audioStreamIndex: Int = 0
    private var audioPacketType: UInt8? = nil
    private var audioBuffer: Buffer? = nil
    private(set) var audioDecoder: AudioDecoder? = nil

    /**
     Creates a player reading MPEG-PS data from `buffer`.
     */
    init(buffer: Buffer) {
        self.demuxer = Demuxer(buffer: buffer)
        _ = self.initDecoders()
    }

    /**
     Creates a player for a file that contains the whole MPEG-PS data.
     */
    convenience init(data: Data) {
        self.init(buffer: Buffer(data: data))
    }

    /**
     Creates a player streaming the file at `url` from disk. Returns nil if the
     file can not be opened.
     */
    convenience init?(url: URL) {
        guard let buffer = Buffer.streaming(url: url) else {
            return nil
        }
        self.init(buffer: buffer)
    }

    /**
     Whether there are headers on all available streams, so the number of
     streams, video dimensions, framerate and audio samplerate are known.
     This is false if the source is not an MPEG-PS file or - when data is
     still being written to the buffer - when not enough data is available yet.
     */
    var hasHeaders: Bool {
        if !self.demuxer.hasHeaders {
            return false
        }

        if !self.initDecoders() {
            return false
        }

        if let videoDecoder = self.videoDecoder, !videoDecoder.hasHeader {
            return false
        }
        if let audioDecoder = self.audioDecoder, !audioDecoder.hasHeader {
            return false
        }

        return true
    }

    /**
     Scans up to `probeSize` bytes for the actual number of video and audio
     streams. For certain files (e.g. VideoCD) this is more accurate than the
     numbers reported in the headers. Only use it with seekable sources.
     Returns true if any stream was found.
     */
    @discardableResult
    func probe(size probeSize: Int) -> Bool {
        if !self.demuxer.probe(size: probeSize) {
            return false
        }

        // Re-init decoders
        self.hasDecoders = false
        self.videoPacketType = nil
        self.audioPacketType = nil
        return self.initDecoders()
    }

    /**
     Whether video is decoded. Default true.
     */
    var isVideoEnabled: Bool {
        get {
            return self.videoEnabled
        }
        set {
            self.videoEnabled = newValue

            if !newValue {
                self.videoPacketType = nil
                return
            }

            self.videoPacketType = (self.initDecoders() && self.videoDecoder != nil)
                ? PacketTypes.video
                : nil
        }
    }

    /**
     Whether audio is decoded. Default true.
     */
    var isAudioEnabled: Bool {
        get {
            return self.audioEnabled
        }
        set {
            self.audioEnabled = newValue

            if !newValue {
                self.audioPacketType = nil
                return
            }

            self.audioPacketType = (self.initDecoders() && self.audioDecoder != nil)
                ? PacketTypes.audio1 + UInt8(self.audioStreamIndex)
                : nil
        }
    }

    /**
     The audio stream to decode (0--3). Default 0.
     */
    var audioStream: Int {
        get {
            return self.audioStreamIndex
        }
        set {
            if newValue < 0 || newValue > 3 {
                return
            }
            self.audioStreamIndex = newValue

            // Set the correct audio packet type
            self.isAudioEnabled = self.audioEnabled
        }
    }

    /**
     Number of video streams (0--1) reported in the system header.
     */
    var numVideoStreams: Int {
        return self.demuxer.numVideoStreams
    }

    /**
     Number of audio streams (0--4) reported in the system header.
     */
    var numAudioStreams: Int {
        return self.demuxer.numAudioStreams
    }

    /**
     Display width of the video stream.
     */
    var width: Int {
        guard self.initDecoders(), let videoDecoder = self.videoDecoder else {
            return 0
        }
        return videoDecoder.displayWidth
    }

    /**
     Display height of the video stream.
     */
    var height: Int {
        guard self.initDecoders(), let videoDecoder = self.videoDecoder else {
            return 0
        }
        return videoDecoder.displayHeight
    }

    /**
     Frames per second of the video stream.
     */
    var framerate: Double {
        guard self.initDecoders(), let videoDecoder = self.videoDecoder, videoDecoder.hasHeader else {
            return 0
        }
        return videoDecoder.framerate
    }

    /**
     Pixel aspect ratio of the video stream as defined by MPEG-1: the height
     of a pixel divided by its width, 1 for square pixels.
     */
    var pixelAspectRatio: Double {
        guard self.initDecoders(), let videoDecoder = self.videoDecoder, videoDecoder.hasHeader else {
            return 0
        }
        return videoDecoder.pixelAspectRatio
    }

    /**
     Width divided by height of the displayed video, taking non-square pixels
     into account. 0 if not known.
     */
    var displayAspectRatio: Double {
        let height = Double(self.height) * self.pixelAspectRatio
        return height > 0 ? Double(self.width) / height : 0
    }

    /**
     Samples per second of the audio stream.
     */
    var samplerate: Int {
        guard self.initDecoders(), let audioDecoder = self.audioDecoder else {
            return 0
        }
        return audioDecoder.samplerate
    }

    /**
     Duration in seconds, nil if it can not be determined. Only available for
     seekable sources with a known size, i.e. files and fixed memory.
     */
    var duration: Double? {
        let type = self.numVideoStreams > 0
            ? PacketTypes.video
            : PacketTypes.audio1 + UInt8(self.audioStreamIndex)
        return self.demuxer.duration(type: type)
    }

    /**
     Rewinds all buffers back to the beginning.
     */
    func rewind() {
        self.videoDecoder?.rewind()
        self.audioDecoder?.rewind()
        self.demuxer.rewind()
        self.time = 0
        self.hasEnded = false
    }

    /**
     Advances the internal time by `tick` seconds and decodes video and audio
     up to this time. A frame-skip is not implemented, everything up to the
     current time is decoded.
     */
    func decode(tick: Double) {
        if !self.initDecoders() {
            return
        }

        let decodeVideo = self.onVideoFrame != nil && self.videoPacketType != nil
        let decodeAudio = self.onAudioSamples != nil && self.audioPacketType != nil

        if !decodeVideo && !decodeAudio {
            // Nothing to do here
            return
        }

        var didDecode = false
        var decodeVideoFailed = false
        var decodeAudioFailed = false

        let videoTargetTime = self.time + tick
        let audioTargetTime = self.time + tick + self.audioLeadTime

        repeat {
            didDecode = false

            if decodeVideo, let videoDecoder = self.videoDecoder, videoDecoder.time < videoTargetTime {
                if let frame = videoDecoder.decode() {
                    self.onVideoFrame?(self, frame)
                    didDecode = true
                } else {
                    decodeVideoFailed = true
                }
            }

            if decodeAudio, let audioDecoder = self.audioDecoder, audioDecoder.time < audioTargetTime {
                if let samples = audioDecoder.decode() {
                    self.onAudioSamples?(self, samples)
                    didDecode = true
                } else {
                    decodeAudioFailed = true
                }
            }
        } while didDecode

        // Did all sources we wanted to decode fail and the demuxer is at the end?
        if (!decodeVideo || decodeVideoFailed) &&
            (!decodeAudio || decodeAudioFailed) &&
            self.demuxer.hasEnded {
            self.handleEnd()
            return
        }

        self.time += tick
    }

    /**
     Decodes and returns one video frame, or nil if no frame could be decoded
     (either because the source ended or data is corrupt). The frame is only
     valid until the next call of this function.
     */
    func decodeVideo() -> Frame? {
        if !self.initDecoders() {
            return nil
        }

        guard self.videoPacketType != nil, let videoDecoder = self.videoDecoder else {
            return nil
        }

        let frame = videoDecoder.decode()
        if let frame = frame {
            self.time = frame.time
        } else if self.demuxer.hasEnded {
            self.handleEnd()
        }
        return frame
    }

    /**
     Decodes and returns one frame of audio samples, or nil if no samples
     could be decoded (either because the source ended or data is corrupt).
     */
    func decodeAudio() -> Samples? {
        if !self.initDecoders() {
            return nil
        }

        guard self.audioPacketType != nil, let audioDecoder = self.audioDecoder else {
            return nil
        }

        let samples = audioDecoder.decode()
        if let samples = samples {
            self.time = samples.time
        } else if self.demuxer.hasEnded {
            self.handleEnd()
        }
        return samples
    }

    /**
     Seeks to the given time, clamped between 0 and the duration. Only works
     with seekable sources, i.e. files, fixed memory and appending buffers.

     If `exact` is true, this seeks to the exact time, otherwise to the last
     intra frame just before it. Exact seeking can be slow, because all frames
     up to the seeked one have to be decoded on top of the previous intra
     frame.

     If seeking succeeds, `onVideoFrame` is called exactly once with the target
     frame. If audio is enabled, `onAudioSamples` is called any number of
     times, until the `audioLeadTime` is satisfied. Returns true if seeking
     succeeded.
     */
    @discardableResult
    func seek(to time: Double, exact: Bool) -> Bool {
        guard let frame = self.seekFrame(to: time, exact: exact) else {
            return false
        }

        self.onVideoFrame?(self, frame)

        // If audio is not enabled we are done here.
        guard let audioPacketType = self.audioPacketType,
            let audioDecoder = self.audioDecoder,
            let videoPacketType = self.videoPacketType else {
            return true
        }

        // Sync up Audio. This demuxes more packets until the first audio
        // packet with a PTS greater than the current time is found. decode()
        // is then called to decode enough audio data to satisfy the
        // audioLeadTime.

        let startTime = self.demuxer.startTime(type: videoPacketType) ?? 0
        audioDecoder.rewind()

        while let packet = self.demuxer.decode() {
            if packet.type == videoPacketType {
                self.videoBuffer?.write(packet.data)
            } else if packet.type == audioPacketType, let pts = packet.pts, pts - startTime > self.time {
                audioDecoder.time = pts - startTime
                self.audioBuffer?.write(packet.data)
                self.decode(tick: 0)
                break
            }
        }

        return true
    }

    /**
     Like `seek(to:exact:)`, but does not call `onVideoFrame` or
     `onAudioSamples` and makes no attempt to sync audio. Returns the found
     frame or nil if no frame could be found.
     */
    func seekFrame(to time: Double, exact: Bool) -> Frame? {
        if !self.initDecoders() {
            return nil
        }

        guard let type = self.videoPacketType, let videoDecoder = self.videoDecoder, let videoBuffer = self.videoBuffer else {
            return nil
        }

        guard let startTime = self.demuxer.startTime(type: type),
            let duration = self.demuxer.duration(type: type) else {
            return nil
        }

        let time = min(max(time, 0), duration)

        guard let packet = self.demuxer.seek(to: time, type: type, forceIntra: true) else {
            return nil
        }

        // Disable writing to the audio buffer while decoding video
        let previousAudioPacketType = self.audioPacketType
        self.audioPacketType = nil

        // Clear video buffer and decode the found packet
        videoDecoder.rewind()
        videoDecoder.time = (packet.pts ?? startTime) - startTime
        videoBuffer.write(packet.data)
        var frame = videoDecoder.decode()

        // If we want to seek to an exact frame, we have to decode all frames
        // on top of the intra frame we just jumped to.
        if exact {
            while let current = frame, current.time < time {
                frame = videoDecoder.decode()
            }
        }

        // Enable writing to the audio buffer again?
        self.audioPacketType = previousAudioPacketType

        if let frame = frame {
            self.time = frame.time
        }

        self.hasEnded = false
        return frame
    }

    private func initDecoders() -> Bool {
        if self.hasDecoders {
            return true
        }

        if !self.demuxer.hasHeaders {
            return false
        }

        let hasVideo = self.demuxer.numVideoStreams > 0
        let hasAudio = self.demuxer.numAudioStreams > 0

        // Set up both packet types and buffers before creating the decoders:
        // creating a decoder already reads packets in search of its header,
        // packets of the other stream are kept in its buffer meanwhile.
        if hasVideo {
            if self.videoEnabled {
                self.videoPacketType = PacketTypes.video
            }
            if self.videoBuffer == nil {
                let buffer = Buffer(capacity: Buffer.defaultSize)
                buffer.loadCallback = { [weak self] _ in
                    guard let self = self else {
                        return
                    }
                    self.readPackets(requestedType: self.videoPacketType)
                }
                self.videoBuffer = buffer
            }
        }

        if hasAudio {
            if self.audioEnabled {
                self.audioPacketType = PacketTypes.audio1 + UInt8(self.audioStreamIndex)
            }
            if self.audioBuffer == nil {
                let buffer = Buffer(capacity: Buffer.defaultSize)
                buffer.loadCallback = { [weak self] _ in
                    guard let self = self else {
                        return
                    }
                    self.readPackets(requestedType: self.audioPacketType)
                }
                self.audioBuffer = buffer
            }
        }

        if let videoBuffer = self.videoBuffer, self.videoDecoder == nil {
            self.videoDecoder = VideoDecoder(buffer: videoBuffer)
        }

        if let audioBuffer = self.audioBuffer, self.audioDecoder == nil {
            self.audioDecoder = AudioDecoder(buffer: audioBuffer)
        }

        self.hasDecoders = true
        return true
    }

    private func handleEnd() {
        if self.loop {
            self.rewind()
        } else {
            self.hasEnded = true
        }
    }

    private func readPackets(requestedType: UInt8?) {
        while let packet = self.demuxer.decode() {
            if packet.type == self.videoPacketType {
                self.videoBuffer?.write(packet.data)
            } else if packet.type == self.audioPacketType {
                self.audioBuffer?.write(packet.data)
            }

            if packet.type == requestedType {
                return
            }
        }

        if self.demuxer.hasEnded {
            self.videoBuffer?.signalEnd()
            self.audioBuffer?.signalEnd()
        }
    }

}

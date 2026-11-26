//
//  Demuxer.swift
//  mpeg
//
//  Created by Mackode - Bartlomiej Makowski on 06/09/2019.
//  Copyright © 2019 pl.mackode. All rights reserved.
//

import Foundation


/**
 System layer start codes
 */
enum StartCodes {
    static let pack: UInt8 = 0xBA
    static let end: UInt8 = 0xB9
    static let system: UInt8 = 0xBB
}

/**
 Packet types - the start codes of the various elementary streams
 */
enum PacketTypes {
    static let priv: UInt8 = 0xBD
    static let audio1: UInt8 = 0xC0
    static let audio2: UInt8 = 0xC1
    static let audio3: UInt8 = 0xC2
    static let audio4: UInt8 = 0xC3
    static let video: UInt8 = 0xE0
}

/**
 Demuxes MPEG Program Stream (PS) data into separate packets.
 */
final class Demuxer {
    let buffer: Buffer
    private(set) var systemClockRef: Double = 0.0

    private var lastFileSize: Int = 0
    private var lastDecodedPts: Double = 0.0
    private var startTime: Double? = nil
    private var cachedDuration: Double? = nil

    private var startCode: UInt8? = nil
    private var hasPackHeader: Bool = false
    private var hasSystemHeader: Bool = false
    private var hasAllHeaders: Bool = false

    private var numAudio: Int = 0
    private var numVideo: Int = 0

    // Length of the packet returned last; it is skipped on the next decode
    private var currentPacketLength: Int = 0

    // Packet whose header was decoded, but whose data is not complete yet
    private var nextPacketType: UInt8 = 0
    private var nextPacketLength: Int = 0
    private var nextPacketPts: Double? = nil

    /**
     Creates a demuxer reading from `buffer`. This also attempts to read the
     pack and system headers.
     */
    init(buffer: Buffer) {
        self.buffer = buffer
        _ = self.hasHeaders
    }

    /**
     Whether pack and system headers have been found. This attempts to read
     them if not present yet.
     */
    var hasHeaders: Bool {
        if self.hasAllHeaders {
            return true
        }

        // Decode pack header
        if !self.hasPackHeader {
            if self.startCode != StartCodes.pack &&
                self.buffer.findStartCode(code: StartCodes.pack) == nil {
                return false
            }

            self.startCode = StartCodes.pack
            if !self.buffer.has(64) {
                return false
            }
            self.startCode = nil

            if self.buffer.read(4) != 0x02 {
                return false
            }

            self.systemClockRef = self.decodeTime()
            self.buffer.skip(1)
            self.buffer.skip(22) // mux_rate * 50
            self.buffer.skip(1)

            self.hasPackHeader = true
        }

        // Decode system header
        if !self.hasSystemHeader {
            if self.startCode != StartCodes.system &&
                self.buffer.findStartCode(code: StartCodes.system) == nil {
                return false
            }

            self.startCode = StartCodes.system
            if !self.buffer.has(56) {
                return false
            }
            self.startCode = nil

            self.buffer.skip(16) // header_length
            self.buffer.skip(24) // rate bound
            self.numAudio = self.buffer.read(6)
            self.buffer.skip(5) // misc flags
            self.numVideo = self.buffer.read(5)

            self.hasSystemHeader = true
        }

        self.hasAllHeaders = true
        return true
    }

    /**
     Scans up to `probeSize` bytes for the actual number of video and audio
     streams. For certain files (e.g. VideoCD) this is more accurate than the
     numbers reported in the system header. Returns true if any stream was
     found.
     */
    @discardableResult
    func probe(size probeSize: Int) -> Bool {
        let previousPosition = self.buffer.tell()

        var videoStream = false
        var audioStreams = [false, false, false, false]
        repeat {
            self.startCode = self.buffer.nextStartCode()
            if let code = self.startCode {
                if code == PacketTypes.video {
                    videoStream = true
                } else if code >= PacketTypes.audio1 && code <= PacketTypes.audio4 {
                    audioStreams[Int(code - PacketTypes.audio1)] = true
                }
            }
        } while self.startCode != nil && self.buffer.tell() - previousPosition < probeSize

        self.numVideo = videoStream ? 1 : 0
        self.numAudio = audioStreams.filter { $0 }.count

        self.seekBuffer(to: previousPosition)
        return self.numVideo > 0 || self.numAudio > 0
    }

    /**
     Number of video streams reported in the system header.
     */
    var numVideoStreams: Int {
        return self.hasHeaders ? self.numVideo : 0
    }

    /**
     Number of audio streams reported in the system header.
     */
    var numAudioStreams: Int {
        return self.hasHeaders ? self.numAudio : 0
    }

    /**
     Whether the buffer has ended. Cleared on seeking or rewinding.
     */
    var hasEnded: Bool {
        return self.buffer.hasEnded
    }

    func rewind() {
        self.buffer.rewind()
        self.currentPacketLength = 0
        self.nextPacketLength = 0
        self.startCode = nil
    }

    /**
     PTS of the first packet of the given type, nil if there is none.
     */
    func startTime(type: UInt8) -> Double? {
        if let startTime = self.startTime {
            return startTime
        }

        let previousPosition = self.buffer.tell()
        let previousStartCode = self.startCode

        // Find first PTS of this type
        self.rewind()
        repeat {
            guard let packet = self.decode() else {
                break
            }
            if packet.type == type {
                self.startTime = packet.pts
            }
        } while self.startTime == nil

        self.seekBuffer(to: previousPosition)
        self.startCode = previousStartCode
        return self.startTime
    }

    /**
     Duration of the stream of the given type, i.e. the span between its
     first and last PTS. Only available for seekable sources with a known size.
     */
    func duration(type: UInt8) -> Double? {
        let fileSize = self.buffer.size

        if self.cachedDuration != nil && self.lastFileSize == fileSize {
            return self.cachedDuration
        }

        let previousPosition = self.buffer.tell()
        let previousStartCode = self.startCode

        // Find last PTS. Start searching 64kb from the end and go further
        // back if needed.
        let startRange = 64 * 1024
        let maxRange = 4096 * 1024
        var range = startRange
        while range <= maxRange {
            var seekPosition = fileSize - range
            if seekPosition < 0 {
                seekPosition = 0
                range = maxRange // Make sure to bail after this round
            }
            self.seekBuffer(to: seekPosition)
            self.currentPacketLength = 0

            var lastPts: Double? = nil
            while let packet = self.decode() {
                if let pts = packet.pts, packet.type == type {
                    lastPts = pts
                }
            }
            if let lastPts = lastPts {
                self.cachedDuration = lastPts - (self.startTime(type: type) ?? 0)
                break
            }
            range *= 2
        }

        self.seekBuffer(to: previousPosition)
        self.startCode = previousStartCode
        self.lastFileSize = fileSize
        return self.cachedDuration
    }

    /**
     Seeks to a packet of the given type with a PTS just before `seekTime`. If
     `forceIntra` is true, only packets containing an intra frame are
     considered - this only makes sense for the video stream. The time is
     0-based, regardless of the first PTS in the source.
     */
    func seek(to seekTime: Double, type: UInt8, forceIntra: Bool) -> Packet? {
        if !self.hasHeaders {
            return nil
        }

        // Using the current time, current byte position and the average bytes
        // per second for this file, try to jump to a byte position that
        // hopefully has packets containing timestamps within one second before
        // the desired seekTime.

        // If we hit close to the seekTime scan through all packets to find the
        // last one (just before the seekTime) containing an intra frame.
        // Otherwise we should at least be closer than before. Calculate the
        // bytes per second for the jumped range and jump again.

        // The number of retries here is hard-limited to a generous amount.
        // Usually the correct range is found after 1--5 jumps, even for files
        // with very variable bitrates. If significantly more jumps are needed,
        // there's probably something wrong with the file and we just avoid
        // getting into an infinite loop. 32 retries should be enough for
        // anybody.

        guard let duration = self.duration(type: type), duration > 0 else {
            return nil
        }
        let fileSize = self.buffer.size
        var byteRate = Demuxer.estimate(Double(fileSize) / duration)

        var currentTime = self.lastDecodedPts
        var scanSpan = 1.0

        var seekTime = min(max(seekTime, 0), duration)
        seekTime += self.startTime ?? 0

        for _ in 0..<32 {
            var foundPacketWithPts = false
            var foundPacketInRange = false
            var lastValidPacketStart = -1
            var firstPacketTime: Double? = nil

            let currentPosition = self.buffer.tell()

            // Estimate byte offset and jump to it.
            let offset = Demuxer.estimate((seekTime - currentTime - scanSpan) * Double(byteRate))
            var seekPosition = currentPosition &+ offset
            if seekPosition < 0 {
                seekPosition = 0
            } else if seekPosition > fileSize - 256 {
                seekPosition = max(fileSize - 256, 0)
            }

            self.seekBuffer(to: seekPosition)

            // Scan through all packets up to the seekTime to find the last
            // packet containing an intra frame.
            while self.buffer.findStartCode(code: type) != nil {
                let packetStart = self.buffer.tell()
                // Skip packet if it has no PTS
                guard let packet = self.decodePacket(type: type), let pts = packet.pts else {
                    continue
                }

                // Bail scanning through packets if we hit one that is outside
                // seekTime - scanSpan.
                // We also adjust the currentTime and byteRate values here so
                // the next iteration can be a bit more precise.
                if pts > seekTime || pts < seekTime - scanSpan {
                    foundPacketWithPts = true
                    byteRate = Demuxer.estimate(Double(seekPosition - currentPosition) / (pts - currentTime))
                    currentTime = pts
                    break
                }

                // If we are still here, it means this packet is in close range
                // to the seekTime. If this is the first packet for this jump
                // position record the PTS. If we later have to back off, when
                // there was no intra frame in this range, we can lower the
                // seekTime to not scan this range again.
                if !foundPacketInRange {
                    foundPacketInRange = true
                    firstPacketTime = pts
                }

                // Check if this is an intra frame packet. If so, record the
                // buffer position of the start of this packet. We want to jump
                // back to it later, when we know it's the last intra frame
                // before desired seek time.
                if forceIntra {
                    let data = packet.data
                    var i = 0
                    while i + 6 < data.count {
                        // Find the picture start code
                        if data[i] == 0x00 && data[i + 1] == 0x00 && data[i + 2] == 0x01 && data[i + 3] == 0x00 {
                            // Bits 11--13 in the picture header contain the
                            // frame type, where 1=Intra
                            if (data[i + 5] & 0x38) == 8 {
                                lastValidPacketStart = packetStart
                            }
                            break
                        }
                        i += 1
                    }
                } else {
                    // If we don't want intra frames, just use the last PTS found.
                    lastValidPacketStart = packetStart
                }
            }

            if lastValidPacketStart != -1 {
                // If there was at least one intra frame in the range scanned
                // above, our search is over. Jump back to the packet and
                // decode it again.
                self.seekBuffer(to: lastValidPacketStart)
                return self.decodePacket(type: type)
            } else if foundPacketInRange, let firstPacketTime = firstPacketTime {
                // If we hit the right range, but still found no intra frame,
                // we have to increase the scanSpan. This is done exponentially
                // to also handle video files with very few intra frames.
                scanSpan *= 2
                seekTime = firstPacketTime
            } else if !foundPacketWithPts {
                // If we didn't find any packet with a PTS, it probably means
                // we reached the end of the file. Estimate byteRate and
                // currentTime accordingly.
                byteRate = Demuxer.estimate(Double(seekPosition - currentPosition) / (duration - currentTime))
                currentTime = duration
            }
        }

        return nil
    }

    /**
     Decodes and returns the next packet, or nil if there is not enough data.
     */
    func decode() -> Packet? {
        if !self.hasHeaders {
            return nil
        }

        if self.currentPacketLength != 0 {
            let bitsTillNextPacket = self.currentPacketLength << 3
            if !self.buffer.has(bitsTillNextPacket) {
                return nil
            }
            self.buffer.skip(bitsTillNextPacket)
            self.currentPacketLength = 0
        }

        // Pending packet waiting for data?
        if self.nextPacketLength != 0 {
            return self.getPacket()
        }

        // Pending packet waiting for header?
        if let startCode = self.startCode {
            return self.decodePacket(type: startCode)
        }

        repeat {
            self.startCode = self.buffer.nextStartCode()
            if let code = self.startCode,
                code == PacketTypes.video || code == PacketTypes.priv ||
                (code >= PacketTypes.audio1 && code <= PacketTypes.audio4) {
                return self.decodePacket(type: code)
            }
        } while self.startCode != nil

        return nil
    }

    private func decodePacket(type: UInt8) -> Packet? {
        if !self.buffer.has(16 << 3) {
            return nil
        }

        self.startCode = nil

        self.nextPacketType = type
        self.nextPacketLength = self.buffer.read(16)
        self.nextPacketLength -= self.buffer.skipBytes(0xFF) // stuffing

        // skip P-STD
        if self.buffer.read(2) == 0x01 {
            self.buffer.skip(16)
            self.nextPacketLength -= 2
        }

        let ptsDtsMarker = self.buffer.read(2)
        if ptsDtsMarker == 0x03 {
            let pts = self.decodeTime()
            self.nextPacketPts = pts
            self.lastDecodedPts = pts
            self.buffer.skip(40) // skip dts
            self.nextPacketLength -= 10
        } else if ptsDtsMarker == 0x02 {
            let pts = self.decodeTime()
            self.nextPacketPts = pts
            self.lastDecodedPts = pts
            self.nextPacketLength -= 5
        } else if ptsDtsMarker == 0x00 {
            self.nextPacketPts = nil
            self.buffer.skip(4)
            self.nextPacketLength -= 1
        } else {
            self.nextPacketLength = 0
            return nil // invalid
        }

        if self.nextPacketLength < 0 {
            self.nextPacketLength = 0
            return nil // invalid
        }

        return self.getPacket()
    }

    private func getPacket() -> Packet? {
        if !self.buffer.has(self.nextPacketLength << 3) {
            return nil
        }

        let start = self.buffer.bytes + (self.buffer.bitIndex >> 3)
        let data = Array(UnsafeBufferPointer(start: start, count: self.nextPacketLength))

        self.currentPacketLength = self.nextPacketLength
        self.nextPacketLength = 0
        return Packet(type: self.nextPacketType, pts: self.nextPacketPts, data: data)
    }

    private func decodeTime() -> Double {
        var clock = self.buffer.read(3) << 30
        self.buffer.skip(1)
        clock |= self.buffer.read(15) << 15
        self.buffer.skip(1)
        clock |= self.buffer.read(15)
        self.buffer.skip(1)
        return Double(clock) / 90000.0
    }

    private func seekBuffer(to position: Int) {
        self.buffer.seek(to: position)
        self.currentPacketLength = 0
        self.nextPacketLength = 0
        self.startCode = nil
    }

    /**
     Truncates an estimated byte rate or offset to an integer. Like a C cast
     on x86-64, values that are out of range - e.g. after a division by zero -
     become Int.min, which makes the next jump go back to the beginning of the
     file and scan from there.
     */
    private static func estimate(_ value: Double) -> Int {
        if value.isNaN || value >= 9223372036854775808.0 || value < -9223372036854775808.0 {
            return Int.min
        }
        return Int(value)
    }

}

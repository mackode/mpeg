//
//  Buffer.swift
//  mpeg
//
//  Created by Mackode - Bartlomiej Makowski on 06/09/2019.
//  Copyright © 2019 pl.mackode. All rights reserved.
//

import Foundation

/**
 Node of a variable length code (Huffman) lookup table.

 Tables are binary trees stored as flat arrays. Reading starts at index 0; for
 every bit read from the stream the next node is `table[index + bit]`. A
 positive `index` points to the next pair of nodes, `0` marks a leaf with the
 decoded `value` and `-1` marks an invalid code.
 */
struct VLC {
    let index: Int
    let value: Int

    init(_ index: Int, _ value: Int) {
        self.index = index
        self.value = value
    }
}

/**
 A VLC lookup table copied to memory that is never freed. Reading through a
 pointer is a lot faster than through an array in unoptimized builds.
 */
struct VLCTable {
    let nodes: UnsafePointer<VLC>

    init(_ nodes: [VLC]) {
        let pointer = UnsafeMutablePointer<VLC>.allocate(capacity: nodes.count)
        pointer.initialize(from: nodes, count: nodes.count)
        self.nodes = UnsafePointer(pointer)
    }
}

/**
 Bit reader and data source used by the demuxer and the decoders.

 A buffer can be backed by:
 - a fixed chunk of memory containing the whole file (`init(data:)`),
 - a growing ring buffer, data that has already been read is discarded
   (`init(capacity:)`),
 - a growing buffer that keeps everything written to it, which enables
   seeking in the already loaded data (`Buffer.forAppending(initialCapacity:)`),
 - an external, seekable source like a file that is loaded on demand
   (`init(source:)`, see `MediaStreamReader`).

 Ring and append buffers can be filled with `write(_:)`. Whenever more data is
 needed `loadCallback` is called, which gives the owner a chance to provide it.
 */
final class Buffer {

    /**
     Default capacity for buffers created by the high-level API.
     */
    static let defaultSize = 128 * 1024

    /**
     Storage strategy of a buffer.
     */
    enum Mode {
        case fixedMemory
        case ring
        case append
        case source
    }

    typealias LoadCallback = (Buffer) -> Void
    typealias SeekCallback = (Buffer, Int) -> Void
    typealias TellCallback = (Buffer) -> Int

    private(set) var bytes: UnsafeMutablePointer<UInt8>
    private(set) var capacity: Int
    private(set) var length: Int = 0
    private(set) var mode: Mode
    private(set) var hasEnded: Bool = false

    // Set by signalEnd(), cleared when more data is written
    private var endSignaled: Bool = false

    /**
     Current read position in bits.
     */
    var bitIndex: Int = 0

    /**
     Size of the whole data of fixed memory and external sources.
     */
    private(set) var totalSize: Int = 0

    /**
     Whether data that has already been read is discarded when new data is
     written or loaded.
     */
    var discardsReadBytes: Bool

    var loadCallback: LoadCallback?
    var seekCallback: SeekCallback?
    var tellCallback: TellCallback?

    /**
     Creates a buffer with a copy of `data`, assuming it contains the whole file.
     */
    init(data: Data) {
        self.capacity = data.count
        self.bytes = UnsafeMutablePointer<UInt8>.allocate(capacity: max(data.count, 1))
        data.copyBytes(to: self.bytes, count: data.count)
        self.length = data.count
        self.totalSize = data.count
        self.mode = .fixedMemory
        self.discardsReadBytes = false
    }

    /**
     Creates an empty ring buffer. The buffer grows as needed, data that has
     already been read is discarded.
     */
    init(capacity: Int) {
        self.capacity = max(capacity, 1)
        self.bytes = UnsafeMutablePointer<UInt8>.allocate(capacity: self.capacity)
        self.mode = .ring
        self.discardsReadBytes = true
    }

    /**
     Creates a buffer that loads data on demand from an external, seekable
     source of `size` bytes, e.g. a file.
     */
    init(source load: @escaping LoadCallback, seek: @escaping SeekCallback, tell: @escaping TellCallback, size: Int, capacity: Int = Buffer.defaultSize) {
        self.capacity = max(capacity, 1)
        self.bytes = UnsafeMutablePointer<UInt8>.allocate(capacity: self.capacity)
        self.mode = .source
        self.discardsReadBytes = true
        self.totalSize = size
        self.loadCallback = load
        self.seekCallback = seek
        self.tellCallback = tell
    }

    /**
     Creates an empty buffer that keeps all data written to it. This allows
     seeking in the already loaded data, e.g. while a file is still downloading.
     */
    static func forAppending(initialCapacity: Int = Buffer.defaultSize) -> Buffer {
        let buffer = Buffer(capacity: initialCapacity)
        buffer.mode = .append
        buffer.discardsReadBytes = false
        return buffer
    }

    /**
     Creates a buffer streaming the file at `url`. Returns nil if the file can
     not be opened.
     */
    static func streaming(url: URL, capacity: Int = Buffer.defaultSize) -> Buffer? {
        guard let reader = MediaStreamReader(url: url) else {
            return nil
        }

        return Buffer(
            source: { buffer in reader.load(into: buffer) },
            seek: { _, offset in reader.seek(to: offset) },
            tell: { _ in reader.offset },
            size: reader.size,
            capacity: capacity
        )
    }

    deinit {
        self.bytes.deallocate()
    }

    /**
     Total size. For external sources this is the size of the source, for all
     other buffers the number of bytes currently in the buffer.
     */
    var size: Int {
        return self.mode == .source ? self.totalSize : self.length
    }

    /**
     Number of remaining (yet unread) bytes in the buffer.
     */
    var remaining: Int {
        return self.length - (self.bitIndex >> 3)
    }

    /**
     Copies data into the buffer, growing it if needed. Returns the number of
     bytes written, which is always the given count, except for fixed memory
     buffers, which can not be written to.
     */
    @discardableResult
    func write(_ source: UnsafeRawBufferPointer) -> Int {
        if self.mode == .fixedMemory {
            return 0
        }

        if self.discardsReadBytes {
            // This should be a ring buffer, but instead it just shifts all
            // unread data to the beginning of the buffer and appends new data
            // at the end. Seems to be good enough.
            self.discardReadBytes()
            if self.mode == .ring {
                self.totalSize = 0
            }
        }

        let count = source.count
        self.reserve(count)

        if count > 0, let base = source.baseAddress {
            (self.bytes + self.length).initialize(from: base.assumingMemoryBound(to: UInt8.self), count: count)
        }
        self.length += count
        self.hasEnded = false
        self.endSignaled = false
        return count
    }

    @discardableResult
    func write(_ data: Data) -> Int {
        return data.withUnsafeBytes { self.write($0) }
    }

    @discardableResult
    func write(_ bytes: [UInt8]) -> Int {
        return bytes.withUnsafeBytes { self.write($0) }
    }

    /**
     Lets an external source write directly into the free space at the end of
     the buffer. `read` receives the destination and the number of free bytes
     and returns the number of bytes it has written. Returning `0` or less
     marks the end of the source.
     */
    func load(_ read: (UnsafeMutablePointer<UInt8>, Int) -> Int) {
        if self.discardsReadBytes {
            self.discardReadBytes()
        }

        if self.capacity == self.length {
            // Everything in the buffer is still needed, make room for more
            self.reserve(self.capacity)
        }

        let bytesRead = read(self.bytes + self.length, self.capacity - self.length)
        if bytesRead > 0 {
            self.length += bytesRead
        } else {
            self.hasEnded = true
        }
    }

    /**
     Marks the current length as the end of this buffer. Should be called after
     the last `write(_:)`.
     */
    func signalEnd() {
        self.totalSize = self.length
        self.endSignaled = true
    }

    /**
     Rewinds the buffer back to the beginning.
     */
    func rewind() {
        self.seek(to: 0)
    }

    /**
     Moves the read position to the given byte offset. Ring buffers can only
     be rewound.
     */
    func seek(to position: Int) {
        self.hasEnded = false

        if let seekCallback = self.seekCallback {
            seekCallback(self, position)
            self.bitIndex = 0
            self.length = 0
        } else if self.mode == .ring {
            if position != 0 {
                // Seeking to non-0 is forbidden for dynamic-mem buffers
                return
            }
            self.bitIndex = 0
            self.length = 0
            self.totalSize = 0
            self.endSignaled = false
        } else if position < self.length {
            self.bitIndex = position << 3
        }
    }

    /**
     Current read position in bytes, relative to the beginning of the source.
     */
    func tell() -> Int {
        if let tellCallback = self.tellCallback {
            return tellCallback(self) + (self.bitIndex >> 3) - self.length
        }
        return self.bitIndex >> 3
    }

    /**
     Drops all bytes before the current read position.
     */
    func discardReadBytes() {
        let bytePosition = min(self.bitIndex >> 3, self.length)
        if bytePosition == self.length {
            self.bitIndex = 0
            self.length = 0
        } else if bytePosition > 0 {
            memmove(self.bytes, self.bytes + bytePosition, self.length - bytePosition)
            self.bitIndex -= bytePosition << 3
            self.length -= bytePosition
        }
    }

    /**
     Checks whether `count` bits are available, attempting to load more data
     if not.
     */
    func has(_ count: Int) -> Bool {
        if (self.length << 3) - self.bitIndex >= count {
            return true
        }

        if let loadCallback = self.loadCallback {
            loadCallback(self)

            if (self.length << 3) - self.bitIndex >= count {
                return true
            }
        }

        // Ring and append buffers end when signaled, the others when all of
        // their data is in the buffer
        let isComplete = (self.mode == .fixedMemory || self.mode == .source) &&
            self.totalSize != 0 && self.length == self.totalSize
        if self.endSignaled || isComplete {
            self.hasEnded = true
        }
        return false
    }

    /**
     Reads `count` bits (at most `Int.bitWidth - 1`) as an unsigned value.
     Returns 0 if not enough data is available.
     */
    func read(_ count: Int) -> Int {
        if !self.has(count) {
            return 0
        }

        var value = 0
        var count = count
        while count > 0 {
            let currentByte = Int(self.bytes[self.bitIndex >> 3])

            let remaining = 8 - (self.bitIndex & 7) // Remaining bits in byte
            let read = remaining < count ? remaining : count // Bits in this run
            let shift = remaining - read
            let mask = 0xFF >> (8 - read)

            value = (value << read) | ((currentByte & (mask << shift)) >> shift)

            self.bitIndex += read
            count -= read
        }

        return value
    }

    /**
     Reads a single bit.
     */
    @inline(__always)
    func readBit() -> Int {
        if self.bitIndex >= (self.length << 3) && !self.has(1) {
            return 0
        }

        let value = (Int(self.bytes[self.bitIndex >> 3]) >> (7 - (self.bitIndex & 7))) & 1
        self.bitIndex += 1
        return value
    }

    /**
     Moves the read position to the next byte boundary.
     */
    func align() {
        self.bitIndex = ((self.bitIndex + 7) >> 3) << 3
    }

    /**
     Skips `count` bits, if available.
     */
    func skip(_ count: Int) {
        if self.has(count) {
            self.bitIndex += count
        }
    }

    /**
     Aligns to the next byte and skips all following bytes equal to `value`.
     Returns the number of bytes skipped.
     */
    @discardableResult
    func skipBytes(_ value: UInt8) -> Int {
        self.align()
        var skipped = 0
        while self.has(8) && self.bytes[self.bitIndex >> 3] == value {
            self.bitIndex += 8
            skipped += 1
        }
        return skipped
    }

    /**
     Moves past the next start code (`00 00 01 xx`) and returns its code `xx`,
     or nil if there is none.
     */
    func nextStartCode() -> UInt8? {
        self.align()

        while self.has(5 << 3) {
            let byteIndex = self.bitIndex >> 3
            if self.bytes[byteIndex] == 0x00 &&
                self.bytes[byteIndex + 1] == 0x00 &&
                self.bytes[byteIndex + 2] == 0x01 {
                self.bitIndex = (byteIndex + 4) << 3
                return self.bytes[byteIndex + 3]
            }
            self.bitIndex += 8
        }
        return nil
    }

    /**
     Moves past the next start code with the given code. Returns the code, or
     nil if it was not found.
     */
    func findStartCode(code: UInt8) -> UInt8? {
        while true {
            let current = self.nextStartCode()
            if current == nil || current == code {
                return current
            }
        }
    }

    /**
     Checks whether a start code with the given code follows, without moving
     the read position. Returns the code, or nil if it was not found.
     */
    func hasStartCode(code: UInt8) -> UInt8? {
        let previousBitIndex = self.bitIndex
        let previousDiscardsReadBytes = self.discardsReadBytes

        self.discardsReadBytes = false
        let current = self.findStartCode(code: code)

        self.bitIndex = previousBitIndex
        self.discardsReadBytes = previousDiscardsReadBytes
        return current
    }

    /**
     Checks whether the next `bitCount` bits contain any set bit, without
     moving the read position.
     */
    func peekNonZero(_ bitCount: Int) -> Bool {
        if !self.has(bitCount) {
            return false
        }

        let value = self.read(bitCount)
        self.bitIndex -= bitCount
        return value != 0
    }

    /**
     Reads a variable length code using the given lookup table.
     */
    func readVLC(_ table: VLCTable) -> Int {
        // Work on local copies of the read state - this is called for most
        // bits of a video stream and accessing properties is comparably slow
        // in unoptimized builds
        let nodes = table.nodes
        var bytes = self.bytes
        var bitCount = self.length << 3
        var bitIndex = self.bitIndex
        var index = 0

        while true {
            let bit: Int
            if bitIndex < bitCount {
                bit = (Int(bytes[bitIndex >> 3]) >> (7 - (bitIndex & 7))) & 1
                bitIndex += 1
            } else {
                // Out of data, the slow path may load more
                self.bitIndex = bitIndex
                bit = self.readBit()
                bytes = self.bytes
                bitCount = self.length << 3
                bitIndex = self.bitIndex
            }

            let state = nodes[index + bit]
            if state.index <= 0 {
                self.bitIndex = bitIndex
                return state.value
            }
            index = state.index
        }
    }

    /**
     Grows the storage so that at least `count` more bytes fit after the
     current data.
     */
    private func reserve(_ count: Int) {
        if self.capacity - self.length >= count {
            return
        }

        var newSize = max(self.capacity, 1)
        repeat {
            newSize *= 2
        } while newSize - self.length < count

        let newBytes = UnsafeMutablePointer<UInt8>.allocate(capacity: newSize)
        newBytes.initialize(from: self.bytes, count: self.length)
        self.bytes.deallocate()
        self.bytes = newBytes
        self.capacity = newSize
    }

}

//
//  MediaStreamReader.swift
//  mpeg
//
//  Created by Mackode - Bartlomiej Makowski on 14/09/2019.
//  Copyright © 2019 pl.mackode. All rights reserved.
//

import Foundation

/**
 Reads a media file in chunks on demand, so the whole file never has to be
 kept in memory. Used as the data source of a `Buffer` (see
 `Buffer.streaming(url:)`), which calls `load(into:)` whenever it needs more
 data and `seek(to:)` when the demuxer jumps around in the file.
 */
final class MediaStreamReader {
    let url: URL

    /**
     Size of the file in bytes.
     */
    let size: Int

    /**
     Position in the file of the next byte to be read.
     */
    private(set) var offset: Int = 0

    private var inputStream: InputStream

    init?(url: URL) {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
            let size = (attributes[.size] as? NSNumber)?.intValue,
            let inputStream = InputStream(url: url) else {
            return nil
        }

        inputStream.open()
        if inputStream.streamStatus != .open {
            return nil
        }

        self.url = url
        self.size = size
        self.inputStream = inputStream
    }

    deinit {
        self.inputStream.close()
    }

    /**
     Fills the free space of `buffer` with the next chunk of the file.
     */
    func load(into buffer: Buffer) {
        buffer.load { destination, maxLength in
            let bytesRead = self.inputStream.read(destination, maxLength: maxLength)
            if bytesRead < 0, let error = self.inputStream.streamError {
                print("MediaStreamReader: \(error)")
            }

            self.offset += max(bytesRead, 0)
            return bytesRead
        }
    }

    /**
     Moves to the given position in the file.
     */
    func seek(to offset: Int) {
        let offset = min(max(offset, 0), self.size)

        // A stream that has reached its end stays there, even after changing
        // its offset - start over with a fresh one in that case.
        if self.inputStream.streamStatus == .atEnd || self.inputStream.streamStatus == .error {
            self.reopen()
        }

        if self.inputStream.setProperty(NSNumber(value: offset), forKey: .fileCurrentOffsetKey) {
            self.offset = offset
            return
        }

        // The stream does not support seeking - read from the start and skip
        // ahead
        self.reopen()

        var scratch = [UInt8](repeating: 0, count: 64 * 1024)
        while self.offset < offset {
            let bytesRead = self.inputStream.read(&scratch, maxLength: min(scratch.count, offset - self.offset))
            if bytesRead <= 0 {
                break
            }
            self.offset += bytesRead
        }
    }

    private func reopen() {
        self.inputStream.close()
        self.offset = 0

        guard let inputStream = InputStream(url: self.url) else {
            return
        }
        inputStream.open()
        self.inputStream = inputStream
    }

}

//
//  FrameTests.swift
//  mpegTests
//
//  Created by Mackode - Bartlomiej Makowski on 26/11/2026.
//  Copyright © 2026 pl.mackode. All rights reserved.
//

import XCTest
@testable import mpeg

class FrameTests: XCTestCase {

    func testConvertsBT601Colors() {
        let frame = FrameTests.frame(y: 235, cb: 128, cr: 128)
        XCTAssertEqual(frame.pixels(format: .rgb), [UInt8](repeating: 254, count: 2 * 2 * 3), "White")

        XCTAssertEqual(FrameTests.frame(y: 16, cb: 128, cr: 128).pixels(format: .rgb)[0..<3], [0, 0, 0], "Black")
        XCTAssertEqual(FrameTests.frame(y: 126, cb: 128, cr: 128).pixels(format: .rgb)[0..<3], [128, 128, 128], "Gray")
        XCTAssertEqual(FrameTests.frame(y: 81, cb: 90, cr: 240).pixels(format: .rgb)[0..<3], [253, 0, 0], "Red")
        XCTAssertEqual(FrameTests.frame(y: 145, cb: 54, cr: 34).pixels(format: .rgb)[0..<3], [0, 255, 0], "Green")
        XCTAssertEqual(FrameTests.frame(y: 41, cb: 240, cr: 110).pixels(format: .rgb)[0..<3], [0, 0, 254], "Blue")
    }

    func testOrdersComponentsByPixelFormat() {
        let frame = FrameTests.frame(y: 81, cb: 90, cr: 240)

        XCTAssertEqual(frame.pixels(format: .rgb)[0..<3], [253, 0, 0])
        XCTAssertEqual(frame.pixels(format: .bgr)[0..<3], [0, 0, 253])
        XCTAssertEqual(frame.pixels(format: .rgba)[0..<4], [253, 0, 0, 255])
        XCTAssertEqual(frame.pixels(format: .bgra)[0..<4], [0, 0, 253, 255])
        XCTAssertEqual(frame.pixels(format: .argb)[0..<4], [255, 253, 0, 0])
        XCTAssertEqual(frame.pixels(format: .abgr)[0..<4], [255, 0, 0, 253])
    }

    func testConvertsOnlyTheDisplayedArea() {
        // Planes are 16x16, the displayed frame is only 3x3
        let frame = Frame(width: 3, height: 3, lumaWidth: 16, lumaHeight: 16)
        for i in 0..<(16 * 16) {
            frame.y.data[i] = UInt8(16 + i % 16)
        }

        let pixels = frame.pixels(format: .bgra)
        XCTAssertEqual(pixels.count, 3 * 3 * 4)
        // Third pixel of the second row
        XCTAssertEqual(pixels[(1 * 3 + 2) * 4], Frame.clamp(((2) * 76309) >> 16))
    }

    func testRespectsStride() {
        let frame = FrameTests.frame(y: 235, cb: 128, cr: 128)
        var destination = [UInt8](repeating: 7, count: 2 * 10)

        destination.withUnsafeMutableBufferPointer { buffer in
            frame.convert(to: .rgb, destination: buffer.baseAddress!, stride: 10)
        }

        XCTAssertEqual(Array(destination[0..<6]), [UInt8](repeating: 254, count: 6))
        XCTAssertEqual(Array(destination[6..<10]), [7, 7, 7, 7], "Padding at the end of a row is untouched")
        XCTAssertEqual(Array(destination[10..<16]), [UInt8](repeating: 254, count: 6))
    }

    /**
     A 2x2 frame of a single color.
     */
    private static func frame(y: UInt8, cb: UInt8, cr: UInt8) -> Frame {
        let frame = Frame(width: 2, height: 2, lumaWidth: 16, lumaHeight: 16)
        for i in 0..<(16 * 16) {
            frame.y.data[i] = y
        }
        for i in 0..<(8 * 8) {
            frame.cb.data[i] = cb
            frame.cr.data[i] = cr
        }
        return frame
    }

}

//
//  Frame.swift
//  mpeg
//
//  Created by Mackode - Bartlomiej Makowski on 26/11/2026.
//  Copyright © 2026 pl.mackode. All rights reserved.
//

import Foundation

/**
 One plane (Y, Cr or Cb) of a decoded video frame.

 The size of a plane is always rounded up to full macroblocks (16px), so it
 does *not* denote the size of the displayed frame. The chroma planes have
 half the width and height of the luma plane.
 */
final class Plane {
    let width: Int
    let height: Int

    /**
     The `width * height` bytes of the plane, row by row.
     */
    let data: UnsafeMutablePointer<UInt8>

    init(width: Int, height: Int, value: UInt8) {
        self.width = width
        self.height = height
        self.data = UnsafeMutablePointer<UInt8>.allocate(capacity: max(width * height, 1))
        self.data.initialize(repeating: value, count: max(width * height, 1))
    }

    deinit {
        self.data.deallocate()
    }

    /**
     A copy of the plane data.
     */
    var bytes: [UInt8] {
        return Array(UnsafeBufferPointer(start: self.data, count: self.width * self.height))
    }
}

/**
 Decoded video frame in YCrCb 4:2:0 format.

 `width` and `height` denote the display size of the frame, which may be
 smaller than the size of the planes. Frames are owned and reused by the
 decoder: a frame returned by a decoder is only valid until the next call of
 its decode function.
 */
final class Frame {
    var time: Double = 0.0
    let width: Int
    let height: Int
    let y: Plane
    let cr: Plane
    let cb: Plane

    init(width: Int, height: Int, lumaWidth: Int, lumaHeight: Int) {
        self.width = width
        self.height = height
        self.y = Plane(width: lumaWidth, height: lumaHeight, value: 16)
        self.cr = Plane(width: lumaWidth >> 1, height: lumaHeight >> 1, value: 128)
        self.cb = Plane(width: lumaWidth >> 1, height: lumaHeight >> 1, value: 128)
    }

    /**
     Byte order of the color components in a converted pixel.
     */
    enum PixelFormat {
        case rgb
        case bgr
        case rgba
        case bgra
        case argb
        case abgr

        var bytesPerPixel: Int {
            switch self {
            case .rgb, .bgr:
                return 3
            default:
                return 4
            }
        }

        // Index of the red, green, blue and alpha component in a pixel,
        // alpha is -1 if there is none
        fileprivate var componentIndices: (r: Int, g: Int, b: Int, a: Int) {
            switch self {
            case .rgb:
                return (0, 1, 2, -1)
            case .bgr:
                return (2, 1, 0, -1)
            case .rgba:
                return (0, 1, 2, 3)
            case .bgra:
                return (2, 1, 0, 3)
            case .argb:
                return (1, 2, 3, 0)
            case .abgr:
                return (3, 2, 1, 0)
            }
        }
    }

    /**
     Converts the frame to interleaved RGB pixels following the BT.601
     standard. `stride` is the number of bytes from one row of `destination`
     to the next and must be at least `width * format.bytesPerPixel`. The
     destination must hold at least `stride * height` bytes. Alpha is set to
     255.
     */
    func convert(to format: PixelFormat, destination: UnsafeMutablePointer<UInt8>, stride: Int) {
        let bpp = format.bytesPerPixel
        let (ri, gi, bi, ai) = format.componentIndices

        let yData = self.y.data
        let crData = self.cr.data
        let cbData = self.cb.data
        let yw = self.y.width
        let cw = self.cb.width

        for row in 0..<self.height {
            let yIndex = row * yw
            let cIndex = (row >> 1) * cw
            var dIndex = row * stride

            for col in 0..<self.width {
                let cr = Int(crData[cIndex + (col >> 1)]) - 128
                let cb = Int(cbData[cIndex + (col >> 1)]) - 128
                let r = (cr * 104597) >> 16
                let g = (cb * 25674 + cr * 53278) >> 16
                let b = (cb * 132201) >> 16

                let y = ((Int(yData[yIndex + col]) - 16) * 76309) >> 16
                destination[dIndex + ri] = Frame.clamp(y + r)
                destination[dIndex + gi] = Frame.clamp(y - g)
                destination[dIndex + bi] = Frame.clamp(y + b)
                if ai >= 0 {
                    destination[dIndex + ai] = 255
                }
                dIndex += bpp
            }
        }
    }

    /**
     The frame converted to tightly packed pixels of the given format.
     */
    func pixels(format: PixelFormat) -> [UInt8] {
        let stride = self.width * format.bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: stride * self.height)
        pixels.withUnsafeMutableBufferPointer { buffer in
            if let base = buffer.baseAddress {
                self.convert(to: format, destination: base, stride: stride)
            }
        }
        return pixels
    }

    @inline(__always)
    static func clamp(_ n: Int) -> UInt8 {
        if n > 255 {
            return 255
        }
        if n < 0 {
            return 0
        }
        return UInt8(truncatingIfNeeded: n)
    }
}

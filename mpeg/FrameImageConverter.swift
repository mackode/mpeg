//
//  FrameImageConverter.swift
//  mpeg
//
//  Created by Mackode - Bartlomiej Makowski on 26/11/2026.
//  Copyright © 2026 pl.mackode. All rights reserved.
//

import Accelerate
import CoreGraphics
import Foundation

/**
 Converts decoded YCrCb frames to RGB images for display.

 Uses the SIMD optimized conversion of vImage, falling back to
 `Frame.convert(to:destination:stride:)` if it is not available.
 */
final class FrameImageConverter {
    private var conversion: vImage_YpCbCrToARGB
    private let hasConversion: Bool
    private let colorSpace = CGColorSpaceCreateDeviceRGB()

    // vImage produces ARGB, reorder it to BGRA - the native format of iOS
    private let permuteMap: [UInt8] = [3, 2, 1, 0]

    init() {
        // MPEG-1 uses BT.601 with video range values (Y 16-235, Cb/Cr 16-240)
        var pixelRange = vImage_YpCbCrPixelRange(
            Yp_bias: 16, CbCr_bias: 128,
            YpRangeMax: 235, CbCrRangeMax: 240,
            YpMax: 255, YpMin: 0,
            CbCrMax: 255, CbCrMin: 0
        )
        var conversion = vImage_YpCbCrToARGB()
        let error = vImageConvert_YpCbCrToARGB_GenerateConversion(
            kvImage_YpCbCrToARGBMatrix_ITU_R_601_4!,
            &pixelRange,
            &conversion,
            kvImage420Yp8_Cb8_Cr8,
            kvImageARGB8888,
            vImage_Flags(kvImageNoFlags)
        )
        self.conversion = conversion
        self.hasConversion = error == kvImageNoError
    }

    /**
     Converts the frame to an image of its display size.
     */
    func image(from frame: Frame) -> CGImage? {
        // Convert the whole planes - their size is always a multiple of 16 -
        // and crop to the display size when creating the image
        let width = frame.y.width
        let height = frame.y.height
        let bytesPerRow = width * 4

        var pixels = Data(count: bytesPerRow * height)
        pixels.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            guard let base = buffer.baseAddress else {
                return
            }

            if self.hasConversion {
                var y = vImage_Buffer(data: frame.y.data, height: vImagePixelCount(frame.y.height), width: vImagePixelCount(frame.y.width), rowBytes: frame.y.width)
                var cb = vImage_Buffer(data: frame.cb.data, height: vImagePixelCount(frame.cb.height), width: vImagePixelCount(frame.cb.width), rowBytes: frame.cb.width)
                var cr = vImage_Buffer(data: frame.cr.data, height: vImagePixelCount(frame.cr.height), width: vImagePixelCount(frame.cr.width), rowBytes: frame.cr.width)
                var destination = vImage_Buffer(data: base, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: bytesPerRow)

                let error = vImageConvert_420Yp8_Cb8_Cr8ToARGB8888(
                    &y, &cb, &cr, &destination,
                    &self.conversion,
                    self.permuteMap,
                    255,
                    vImage_Flags(kvImageNoFlags)
                )
                if error == kvImageNoError {
                    return
                }
            }

            frame.convert(to: .bgra, destination: base.assumingMemoryBound(to: UInt8.self), stride: bytesPerRow)
        }

        guard let provider = CGDataProvider(data: pixels as CFData) else {
            return nil
        }

        return CGImage(
            width: frame.width,
            height: frame.height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: self.colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

}

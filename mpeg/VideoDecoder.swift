//
//  VideoDecoder.swift
//  mpeg
//
//  Created by Mackode - Bartlomiej Makowski on 06/09/2019.
//  Copyright © 2019 pl.mackode. All rights reserved.
//

// Inspired by Java MPEG-1 Video Decoder and Player by Zoltan Korandi
// https://sourceforge.net/projects/javampeg1video/
import Foundation

/**
 Picture coding types
 */
enum PictureTypes {
    static let intra: Int = 1
    static let predictive: Int = 2
    static let b: Int = 3
}

/**
 Video elementary stream start codes
 */
enum VideoStartCodes {
    static let sequence: UInt8 = 0xB3
    static let sliceFirst: UInt8 = 0x01
    static let sliceLast: UInt8 = 0xAF
    static let picture: UInt8 = 0x00
    static let extensionData: UInt8 = 0xB5
    static let userData: UInt8 = 0xB2

    static func isSlice(_ code: UInt8?) -> Bool {
        guard let code = code else {
            return false
        }
        return code >= sliceFirst && code <= sliceLast
    }
}

/**
 Lookup tables of the MPEG-1 video decoder
 */
class VideoConsts {
    /**
     Pixel aspect ratio by aspect_ratio_information - 1
     */
    static let pixelAspectRatio: [Double] = [
        1.0000, 0.6735, 0.7031, 0.7615, 0.8055, 0.8437, 0.8935,
        0.9157, 0.9815, 1.0255, 1.0695, 1.0950, 1.1575, 1.2051
    ]

    /**
     Frames per second by frame_rate_code
     */
    static let pictureRate: [Double] = [
        0.000, 23.976, 24.000, 25.000, 29.970, 30.000, 50.000, 59.940,
        60.000, 0.000, 0.000, 0.000, 0.000, 0.000, 0.000, 0.000
    ]

    /**
     Zig-zag scan order of the DCT coefficients
     */
    static let zigZag: [Int] = [
         0,  1,  8, 16,  9,  2,  3, 10,
        17, 24, 32, 25, 18, 11,  4,  5,
        12, 19, 26, 33, 40, 48, 41, 34,
        27, 20, 13,  6,  7, 14, 21, 28,
        35, 42, 49, 56, 57, 50, 43, 36,
        29, 22, 15, 23, 30, 37, 44, 51,
        58, 59, 52, 45, 38, 31, 39, 46,
        53, 60, 61, 54, 47, 55, 62, 63
    ]

    /**
     Default quantization matrix of intra coded blocks
     */
    static let intraQuantMatrix: [UInt8] = [
         8, 16, 19, 22, 26, 27, 29, 34,
        16, 16, 22, 24, 27, 29, 34, 37,
        19, 22, 26, 27, 29, 34, 34, 38,
        22, 22, 26, 27, 29, 34, 37, 40,
        22, 26, 27, 29, 32, 35, 40, 48,
        26, 27, 29, 32, 35, 40, 48, 58,
        26, 27, 29, 34, 38, 46, 56, 69,
        27, 29, 35, 38, 46, 56, 69, 83
    ]

    /**
     Default quantization matrix of non-intra coded blocks
     */
    static let nonIntraQuantMatrix: [UInt8] = [
        16, 16, 16, 16, 16, 16, 16, 16,
        16, 16, 16, 16, 16, 16, 16, 16,
        16, 16, 16, 16, 16, 16, 16, 16,
        16, 16, 16, 16, 16, 16, 16, 16,
        16, 16, 16, 16, 16, 16, 16, 16,
        16, 16, 16, 16, 16, 16, 16, 16,
        16, 16, 16, 16, 16, 16, 16, 16,
        16, 16, 16, 16, 16, 16, 16, 16
    ]

    /**
     IDCT premultipliers, applied while dequantizing
     */
    static let premultiplierMatrix: [Int] = [
        32, 44, 42, 38, 32, 25, 17,  9,
        44, 62, 58, 52, 44, 35, 24, 12,
        42, 58, 55, 49, 42, 33, 23, 12,
        38, 52, 49, 44, 38, 30, 20, 10,
        32, 44, 42, 38, 32, 25, 17,  9,
        25, 35, 33, 30, 25, 20, 14,  7,
        17, 24, 23, 20, 17, 14,  9,  5,
         9, 12, 12, 10,  9,  7,  5,  2
    ]

    /**
     Macroblock address increment, 34: stuffing, 35: escape
     */
    static let macroblockAddressIncrement: [VLC] = [
        VLC(  1 << 1,        0), VLC(       0,        1),  //   0: x
        VLC(  2 << 1,        0), VLC(  3 << 1,        0),  //   1: 0x
        VLC(  4 << 1,        0), VLC(  5 << 1,        0),  //   2: 00x
        VLC(       0,        3), VLC(       0,        2),  //   3: 01x
        VLC(  6 << 1,        0), VLC(  7 << 1,        0),  //   4: 000x
        VLC(       0,        5), VLC(       0,        4),  //   5: 001x
        VLC(  8 << 1,        0), VLC(  9 << 1,        0),  //   6: 0000x
        VLC(       0,        7), VLC(       0,        6),  //   7: 0001x
        VLC( 10 << 1,        0), VLC( 11 << 1,        0),  //   8: 0000 0x
        VLC( 12 << 1,        0), VLC( 13 << 1,        0),  //   9: 0000 1x
        VLC( 14 << 1,        0), VLC( 15 << 1,        0),  //  10: 0000 00x
        VLC( 16 << 1,        0), VLC( 17 << 1,        0),  //  11: 0000 01x
        VLC( 18 << 1,        0), VLC( 19 << 1,        0),  //  12: 0000 10x
        VLC(       0,        9), VLC(       0,        8),  //  13: 0000 11x
        VLC(      -1,        0), VLC( 20 << 1,        0),  //  14: 0000 000x
        VLC(      -1,        0), VLC( 21 << 1,        0),  //  15: 0000 001x
        VLC( 22 << 1,        0), VLC( 23 << 1,        0),  //  16: 0000 010x
        VLC(       0,       15), VLC(       0,       14),  //  17: 0000 011x
        VLC(       0,       13), VLC(       0,       12),  //  18: 0000 100x
        VLC(       0,       11), VLC(       0,       10),  //  19: 0000 101x
        VLC( 24 << 1,        0), VLC( 25 << 1,        0),  //  20: 0000 0001x
        VLC( 26 << 1,        0), VLC( 27 << 1,        0),  //  21: 0000 0011x
        VLC( 28 << 1,        0), VLC( 29 << 1,        0),  //  22: 0000 0100x
        VLC( 30 << 1,        0), VLC( 31 << 1,        0),  //  23: 0000 0101x
        VLC( 32 << 1,        0), VLC(      -1,        0),  //  24: 0000 0001 0x
        VLC(      -1,        0), VLC( 33 << 1,        0),  //  25: 0000 0001 1x
        VLC( 34 << 1,        0), VLC( 35 << 1,        0),  //  26: 0000 0011 0x
        VLC( 36 << 1,        0), VLC( 37 << 1,        0),  //  27: 0000 0011 1x
        VLC( 38 << 1,        0), VLC( 39 << 1,        0),  //  28: 0000 0100 0x
        VLC(       0,       21), VLC(       0,       20),  //  29: 0000 0100 1x
        VLC(       0,       19), VLC(       0,       18),  //  30: 0000 0101 0x
        VLC(       0,       17), VLC(       0,       16),  //  31: 0000 0101 1x
        VLC(       0,       35), VLC(      -1,        0),  //  32: 0000 0001 00x
        VLC(      -1,        0), VLC(       0,       34),  //  33: 0000 0001 11x
        VLC(       0,       33), VLC(       0,       32),  //  34: 0000 0011 00x
        VLC(       0,       31), VLC(       0,       30),  //  35: 0000 0011 01x
        VLC(       0,       29), VLC(       0,       28),  //  36: 0000 0011 10x
        VLC(       0,       27), VLC(       0,       26),  //  37: 0000 0011 11x
        VLC(       0,       25), VLC(       0,       24),  //  38: 0000 0100 00x
        VLC(       0,       23), VLC(       0,       22),  //  39: 0000 0100 01x
    ]

    /**
     Macroblock types of I-pictures
     */
    static let macroblockTypeIntra: [VLC] = [
        VLC(  1 << 1,        0), VLC(       0,     0x01),  //   0: x
        VLC(      -1,        0), VLC(       0,     0x11),  //   1: 0x
    ]

    /**
     Macroblock types of P-pictures
     */
    static let macroblockTypePredictive: [VLC] = [
        VLC(  1 << 1,        0), VLC(       0,     0x0a),  //   0: x
        VLC(  2 << 1,        0), VLC(       0,     0x02),  //   1: 0x
        VLC(  3 << 1,        0), VLC(       0,     0x08),  //   2: 00x
        VLC(  4 << 1,        0), VLC(  5 << 1,        0),  //   3: 000x
        VLC(  6 << 1,        0), VLC(       0,     0x12),  //   4: 0000x
        VLC(       0,     0x1a), VLC(       0,     0x01),  //   5: 0001x
        VLC(      -1,        0), VLC(       0,     0x11),  //   6: 0000 0x
    ]

    /**
     Macroblock types of B-pictures
     */
    static let macroblockTypeB: [VLC] = [
        VLC(  1 << 1,        0), VLC(  2 << 1,        0),  //   0: x
        VLC(  3 << 1,        0), VLC(  4 << 1,        0),  //   1: 0x
        VLC(       0,     0x0c), VLC(       0,     0x0e),  //   2: 1x
        VLC(  5 << 1,        0), VLC(  6 << 1,        0),  //   3: 00x
        VLC(       0,     0x04), VLC(       0,     0x06),  //   4: 01x
        VLC(  7 << 1,        0), VLC(  8 << 1,        0),  //   5: 000x
        VLC(       0,     0x08), VLC(       0,     0x0a),  //   6: 001x
        VLC(  9 << 1,        0), VLC( 10 << 1,        0),  //   7: 0000x
        VLC(       0,     0x1e), VLC(       0,     0x01),  //   8: 0001x
        VLC(      -1,        0), VLC(       0,     0x11),  //   9: 0000 0x
        VLC(       0,     0x16), VLC(       0,     0x1a),  //  10: 0000 1x
    ]


    /**
     Coded block pattern - which of the 6 blocks of a macroblock are coded
     */
    static let codeBlockPattern: [VLC] = [
        VLC(  1 << 1,        0), VLC(  2 << 1,        0),  //   0: x
        VLC(  3 << 1,        0), VLC(  4 << 1,        0),  //   1: 0x
        VLC(  5 << 1,        0), VLC(  6 << 1,        0),  //   2: 1x
        VLC(  7 << 1,        0), VLC(  8 << 1,        0),  //   3: 00x
        VLC(  9 << 1,        0), VLC( 10 << 1,        0),  //   4: 01x
        VLC( 11 << 1,        0), VLC( 12 << 1,        0),  //   5: 10x
        VLC( 13 << 1,        0), VLC(       0,       60),  //   6: 11x
        VLC( 14 << 1,        0), VLC( 15 << 1,        0),  //   7: 000x
        VLC( 16 << 1,        0), VLC( 17 << 1,        0),  //   8: 001x
        VLC( 18 << 1,        0), VLC( 19 << 1,        0),  //   9: 010x
        VLC( 20 << 1,        0), VLC( 21 << 1,        0),  //  10: 011x
        VLC( 22 << 1,        0), VLC( 23 << 1,        0),  //  11: 100x
        VLC(       0,       32), VLC(       0,       16),  //  12: 101x
        VLC(       0,        8), VLC(       0,        4),  //  13: 110x
        VLC( 24 << 1,        0), VLC( 25 << 1,        0),  //  14: 0000x
        VLC( 26 << 1,        0), VLC( 27 << 1,        0),  //  15: 0001x
        VLC( 28 << 1,        0), VLC( 29 << 1,        0),  //  16: 0010x
        VLC( 30 << 1,        0), VLC( 31 << 1,        0),  //  17: 0011x
        VLC(       0,       62), VLC(       0,        2),  //  18: 0100x
        VLC(       0,       61), VLC(       0,        1),  //  19: 0101x
        VLC(       0,       56), VLC(       0,       52),  //  20: 0110x
        VLC(       0,       44), VLC(       0,       28),  //  21: 0111x
        VLC(       0,       40), VLC(       0,       20),  //  22: 1000x
        VLC(       0,       48), VLC(       0,       12),  //  23: 1001x
        VLC( 32 << 1,        0), VLC( 33 << 1,        0),  //  24: 0000 0x
        VLC( 34 << 1,        0), VLC( 35 << 1,        0),  //  25: 0000 1x
        VLC( 36 << 1,        0), VLC( 37 << 1,        0),  //  26: 0001 0x
        VLC( 38 << 1,        0), VLC( 39 << 1,        0),  //  27: 0001 1x
        VLC( 40 << 1,        0), VLC( 41 << 1,        0),  //  28: 0010 0x
        VLC( 42 << 1,        0), VLC( 43 << 1,        0),  //  29: 0010 1x
        VLC(       0,       63), VLC(       0,        3),  //  30: 0011 0x
        VLC(       0,       36), VLC(       0,       24),  //  31: 0011 1x
        VLC( 44 << 1,        0), VLC( 45 << 1,        0),  //  32: 0000 00x
        VLC( 46 << 1,        0), VLC( 47 << 1,        0),  //  33: 0000 01x
        VLC( 48 << 1,        0), VLC( 49 << 1,        0),  //  34: 0000 10x
        VLC( 50 << 1,        0), VLC( 51 << 1,        0),  //  35: 0000 11x
        VLC( 52 << 1,        0), VLC( 53 << 1,        0),  //  36: 0001 00x
        VLC( 54 << 1,        0), VLC( 55 << 1,        0),  //  37: 0001 01x
        VLC( 56 << 1,        0), VLC( 57 << 1,        0),  //  38: 0001 10x
        VLC( 58 << 1,        0), VLC( 59 << 1,        0),  //  39: 0001 11x
        VLC(       0,       34), VLC(       0,       18),  //  40: 0010 00x
        VLC(       0,       10), VLC(       0,        6),  //  41: 0010 01x
        VLC(       0,       33), VLC(       0,       17),  //  42: 0010 10x
        VLC(       0,        9), VLC(       0,        5),  //  43: 0010 11x
        VLC(      -1,        0), VLC( 60 << 1,        0),  //  44: 0000 000x
        VLC( 61 << 1,        0), VLC( 62 << 1,        0),  //  45: 0000 001x
        VLC(       0,       58), VLC(       0,       54),  //  46: 0000 010x
        VLC(       0,       46), VLC(       0,       30),  //  47: 0000 011x
        VLC(       0,       57), VLC(       0,       53),  //  48: 0000 100x
        VLC(       0,       45), VLC(       0,       29),  //  49: 0000 101x
        VLC(       0,       38), VLC(       0,       26),  //  50: 0000 110x
        VLC(       0,       37), VLC(       0,       25),  //  51: 0000 111x
        VLC(       0,       43), VLC(       0,       23),  //  52: 0001 000x
        VLC(       0,       51), VLC(       0,       15),  //  53: 0001 001x
        VLC(       0,       42), VLC(       0,       22),  //  54: 0001 010x
        VLC(       0,       50), VLC(       0,       14),  //  55: 0001 011x
        VLC(       0,       41), VLC(       0,       21),  //  56: 0001 100x
        VLC(       0,       49), VLC(       0,       13),  //  57: 0001 101x
        VLC(       0,       35), VLC(       0,       19),  //  58: 0001 110x
        VLC(       0,       11), VLC(       0,        7),  //  59: 0001 111x
        VLC(       0,       39), VLC(       0,       27),  //  60: 0000 0001x
        VLC(       0,       59), VLC(       0,       55),  //  61: 0000 0010x
        VLC(       0,       47), VLC(       0,       31),  //  62: 0000 0011x
    ]

    /**
     Motion vector codes
     */
    static let motion: [VLC] = [
        VLC(  1 << 1,        0), VLC(       0,        0),  //   0: x
        VLC(  2 << 1,        0), VLC(  3 << 1,        0),  //   1: 0x
        VLC(  4 << 1,        0), VLC(  5 << 1,        0),  //   2: 00x
        VLC(       0,        1), VLC(       0,       -1),  //   3: 01x
        VLC(  6 << 1,        0), VLC(  7 << 1,        0),  //   4: 000x
        VLC(       0,        2), VLC(       0,       -2),  //   5: 001x
        VLC(  8 << 1,        0), VLC(  9 << 1,        0),  //   6: 0000x
        VLC(       0,        3), VLC(       0,       -3),  //   7: 0001x
        VLC( 10 << 1,        0), VLC( 11 << 1,        0),  //   8: 0000 0x
        VLC( 12 << 1,        0), VLC( 13 << 1,        0),  //   9: 0000 1x
        VLC(      -1,        0), VLC( 14 << 1,        0),  //  10: 0000 00x
        VLC( 15 << 1,        0), VLC( 16 << 1,        0),  //  11: 0000 01x
        VLC( 17 << 1,        0), VLC( 18 << 1,        0),  //  12: 0000 10x
        VLC(       0,        4), VLC(       0,       -4),  //  13: 0000 11x
        VLC(      -1,        0), VLC( 19 << 1,        0),  //  14: 0000 001x
        VLC( 20 << 1,        0), VLC( 21 << 1,        0),  //  15: 0000 010x
        VLC(       0,        7), VLC(       0,       -7),  //  16: 0000 011x
        VLC(       0,        6), VLC(       0,       -6),  //  17: 0000 100x
        VLC(       0,        5), VLC(       0,       -5),  //  18: 0000 101x
        VLC( 22 << 1,        0), VLC( 23 << 1,        0),  //  19: 0000 0011x
        VLC( 24 << 1,        0), VLC( 25 << 1,        0),  //  20: 0000 0100x
        VLC( 26 << 1,        0), VLC( 27 << 1,        0),  //  21: 0000 0101x
        VLC( 28 << 1,        0), VLC( 29 << 1,        0),  //  22: 0000 0011 0x
        VLC( 30 << 1,        0), VLC( 31 << 1,        0),  //  23: 0000 0011 1x
        VLC( 32 << 1,        0), VLC( 33 << 1,        0),  //  24: 0000 0100 0x
        VLC(       0,       10), VLC(       0,      -10),  //  25: 0000 0100 1x
        VLC(       0,        9), VLC(       0,       -9),  //  26: 0000 0101 0x
        VLC(       0,        8), VLC(       0,       -8),  //  27: 0000 0101 1x
        VLC(       0,       16), VLC(       0,      -16),  //  28: 0000 0011 00x
        VLC(       0,       15), VLC(       0,      -15),  //  29: 0000 0011 01x
        VLC(       0,       14), VLC(       0,      -14),  //  30: 0000 0011 10x
        VLC(       0,       13), VLC(       0,      -13),  //  31: 0000 0011 11x
        VLC(       0,       12), VLC(       0,      -12),  //  32: 0000 0100 00x
        VLC(       0,       11), VLC(       0,      -11),  //  33: 0000 0100 01x
    ]

    /**
     Size of the DC coefficient differential of luminance blocks
     */
    static let dctSizeLuminance: [VLC] = [
        VLC(  1 << 1,        0), VLC(  2 << 1,        0),  //   0: x
        VLC(       0,        1), VLC(       0,        2),  //   1: 0x
        VLC(  3 << 1,        0), VLC(  4 << 1,        0),  //   2: 1x
        VLC(       0,        0), VLC(       0,        3),  //   3: 10x
        VLC(       0,        4), VLC(  5 << 1,        0),  //   4: 11x
        VLC(       0,        5), VLC(  6 << 1,        0),  //   5: 111x
        VLC(       0,        6), VLC(  7 << 1,        0),  //   6: 1111x
        VLC(       0,        7), VLC(  8 << 1,        0),  //   7: 1111 1x
        VLC(       0,        8), VLC(      -1,        0),  //   8: 1111 11x
    ]

    /**
     Size of the DC coefficient differential of chrominance blocks
     */
    static let dctSizeChrominance: [VLC] = [
        VLC(  1 << 1,        0), VLC(  2 << 1,        0),  //   0: x
        VLC(       0,        0), VLC(       0,        1),  //   1: 0x
        VLC(       0,        2), VLC(  3 << 1,        0),  //   2: 1x
        VLC(       0,        3), VLC(  4 << 1,        0),  //   3: 11x
        VLC(       0,        4), VLC(  5 << 1,        0),  //   4: 111x
        VLC(       0,        5), VLC(  6 << 1,        0),  //   5: 1111x
        VLC(       0,        6), VLC(  7 << 1,        0),  //   6: 1111 1x
        VLC(       0,        7), VLC(  8 << 1,        0),  //   7: 1111 11x
        VLC(       0,        8), VLC(      -1,        0),  //   8: 1111 111x
    ]


    /**
     DCT coefficients, run (0xff00) and level (0x00ff). Decoded values are
     unsigned, the sign bit follows in the stream. 0xffff: escape
     */
    static let dctCoeff: [VLC] = [
        VLC(  1 << 1,        0), VLC(       0,   0x0001),  //   0: x
        VLC(  2 << 1,        0), VLC(  3 << 1,        0),  //   1: 0x
        VLC(  4 << 1,        0), VLC(  5 << 1,        0),  //   2: 00x
        VLC(  6 << 1,        0), VLC(       0,   0x0101),  //   3: 01x
        VLC(  7 << 1,        0), VLC(  8 << 1,        0),  //   4: 000x
        VLC(  9 << 1,        0), VLC( 10 << 1,        0),  //   5: 001x
        VLC(       0,   0x0002), VLC(       0,   0x0201),  //   6: 010x
        VLC( 11 << 1,        0), VLC( 12 << 1,        0),  //   7: 0000x
        VLC( 13 << 1,        0), VLC( 14 << 1,        0),  //   8: 0001x
        VLC( 15 << 1,        0), VLC(       0,   0x0003),  //   9: 0010x
        VLC(       0,   0x0401), VLC(       0,   0x0301),  //  10: 0011x
        VLC( 16 << 1,        0), VLC(       0,   0xffff),  //  11: 0000 0x
        VLC( 17 << 1,        0), VLC( 18 << 1,        0),  //  12: 0000 1x
        VLC(       0,   0x0701), VLC(       0,   0x0601),  //  13: 0001 0x
        VLC(       0,   0x0102), VLC(       0,   0x0501),  //  14: 0001 1x
        VLC( 19 << 1,        0), VLC( 20 << 1,        0),  //  15: 0010 0x
        VLC( 21 << 1,        0), VLC( 22 << 1,        0),  //  16: 0000 00x
        VLC(       0,   0x0202), VLC(       0,   0x0901),  //  17: 0000 10x
        VLC(       0,   0x0004), VLC(       0,   0x0801),  //  18: 0000 11x
        VLC( 23 << 1,        0), VLC( 24 << 1,        0),  //  19: 0010 00x
        VLC( 25 << 1,        0), VLC( 26 << 1,        0),  //  20: 0010 01x
        VLC( 27 << 1,        0), VLC( 28 << 1,        0),  //  21: 0000 000x
        VLC( 29 << 1,        0), VLC( 30 << 1,        0),  //  22: 0000 001x
        VLC(       0,   0x0d01), VLC(       0,   0x0006),  //  23: 0010 000x
        VLC(       0,   0x0c01), VLC(       0,   0x0b01),  //  24: 0010 001x
        VLC(       0,   0x0302), VLC(       0,   0x0103),  //  25: 0010 010x
        VLC(       0,   0x0005), VLC(       0,   0x0a01),  //  26: 0010 011x
        VLC( 31 << 1,        0), VLC( 32 << 1,        0),  //  27: 0000 0000x
        VLC( 33 << 1,        0), VLC( 34 << 1,        0),  //  28: 0000 0001x
        VLC( 35 << 1,        0), VLC( 36 << 1,        0),  //  29: 0000 0010x
        VLC( 37 << 1,        0), VLC( 38 << 1,        0),  //  30: 0000 0011x
        VLC( 39 << 1,        0), VLC( 40 << 1,        0),  //  31: 0000 0000 0x
        VLC( 41 << 1,        0), VLC( 42 << 1,        0),  //  32: 0000 0000 1x
        VLC( 43 << 1,        0), VLC( 44 << 1,        0),  //  33: 0000 0001 0x
        VLC( 45 << 1,        0), VLC( 46 << 1,        0),  //  34: 0000 0001 1x
        VLC(       0,   0x1001), VLC(       0,   0x0502),  //  35: 0000 0010 0x
        VLC(       0,   0x0007), VLC(       0,   0x0203),  //  36: 0000 0010 1x
        VLC(       0,   0x0104), VLC(       0,   0x0f01),  //  37: 0000 0011 0x
        VLC(       0,   0x0e01), VLC(       0,   0x0402),  //  38: 0000 0011 1x
        VLC( 47 << 1,        0), VLC( 48 << 1,        0),  //  39: 0000 0000 00x
        VLC( 49 << 1,        0), VLC( 50 << 1,        0),  //  40: 0000 0000 01x
        VLC( 51 << 1,        0), VLC( 52 << 1,        0),  //  41: 0000 0000 10x
        VLC( 53 << 1,        0), VLC( 54 << 1,        0),  //  42: 0000 0000 11x
        VLC( 55 << 1,        0), VLC( 56 << 1,        0),  //  43: 0000 0001 00x
        VLC( 57 << 1,        0), VLC( 58 << 1,        0),  //  44: 0000 0001 01x
        VLC( 59 << 1,        0), VLC( 60 << 1,        0),  //  45: 0000 0001 10x
        VLC( 61 << 1,        0), VLC( 62 << 1,        0),  //  46: 0000 0001 11x
        VLC(      -1,        0), VLC( 63 << 1,        0),  //  47: 0000 0000 000x
        VLC( 64 << 1,        0), VLC( 65 << 1,        0),  //  48: 0000 0000 001x
        VLC( 66 << 1,        0), VLC( 67 << 1,        0),  //  49: 0000 0000 010x
        VLC( 68 << 1,        0), VLC( 69 << 1,        0),  //  50: 0000 0000 011x
        VLC( 70 << 1,        0), VLC( 71 << 1,        0),  //  51: 0000 0000 100x
        VLC( 72 << 1,        0), VLC( 73 << 1,        0),  //  52: 0000 0000 101x
        VLC( 74 << 1,        0), VLC( 75 << 1,        0),  //  53: 0000 0000 110x
        VLC( 76 << 1,        0), VLC( 77 << 1,        0),  //  54: 0000 0000 111x
        VLC(       0,   0x000b), VLC(       0,   0x0802),  //  55: 0000 0001 000x
        VLC(       0,   0x0403), VLC(       0,   0x000a),  //  56: 0000 0001 001x
        VLC(       0,   0x0204), VLC(       0,   0x0702),  //  57: 0000 0001 010x
        VLC(       0,   0x1501), VLC(       0,   0x1401),  //  58: 0000 0001 011x
        VLC(       0,   0x0009), VLC(       0,   0x1301),  //  59: 0000 0001 100x
        VLC(       0,   0x1201), VLC(       0,   0x0105),  //  60: 0000 0001 101x
        VLC(       0,   0x0303), VLC(       0,   0x0008),  //  61: 0000 0001 110x
        VLC(       0,   0x0602), VLC(       0,   0x1101),  //  62: 0000 0001 111x
        VLC( 78 << 1,        0), VLC( 79 << 1,        0),  //  63: 0000 0000 0001x
        VLC( 80 << 1,        0), VLC( 81 << 1,        0),  //  64: 0000 0000 0010x
        VLC( 82 << 1,        0), VLC( 83 << 1,        0),  //  65: 0000 0000 0011x
        VLC( 84 << 1,        0), VLC( 85 << 1,        0),  //  66: 0000 0000 0100x
        VLC( 86 << 1,        0), VLC( 87 << 1,        0),  //  67: 0000 0000 0101x
        VLC( 88 << 1,        0), VLC( 89 << 1,        0),  //  68: 0000 0000 0110x
        VLC( 90 << 1,        0), VLC( 91 << 1,        0),  //  69: 0000 0000 0111x
        VLC(       0,   0x0a02), VLC(       0,   0x0902),  //  70: 0000 0000 1000x
        VLC(       0,   0x0503), VLC(       0,   0x0304),  //  71: 0000 0000 1001x
        VLC(       0,   0x0205), VLC(       0,   0x0107),  //  72: 0000 0000 1010x
        VLC(       0,   0x0106), VLC(       0,   0x000f),  //  73: 0000 0000 1011x
        VLC(       0,   0x000e), VLC(       0,   0x000d),  //  74: 0000 0000 1100x
        VLC(       0,   0x000c), VLC(       0,   0x1a01),  //  75: 0000 0000 1101x
        VLC(       0,   0x1901), VLC(       0,   0x1801),  //  76: 0000 0000 1110x
        VLC(       0,   0x1701), VLC(       0,   0x1601),  //  77: 0000 0000 1111x
        VLC( 92 << 1,        0), VLC( 93 << 1,        0),  //  78: 0000 0000 0001 0x
        VLC( 94 << 1,        0), VLC( 95 << 1,        0),  //  79: 0000 0000 0001 1x
        VLC( 96 << 1,        0), VLC( 97 << 1,        0),  //  80: 0000 0000 0010 0x
        VLC( 98 << 1,        0), VLC( 99 << 1,        0),  //  81: 0000 0000 0010 1x
        VLC(100 << 1,        0), VLC(101 << 1,        0),  //  82: 0000 0000 0011 0x
        VLC(102 << 1,        0), VLC(103 << 1,        0),  //  83: 0000 0000 0011 1x
        VLC(       0,   0x001f), VLC(       0,   0x001e),  //  84: 0000 0000 0100 0x
        VLC(       0,   0x001d), VLC(       0,   0x001c),  //  85: 0000 0000 0100 1x
        VLC(       0,   0x001b), VLC(       0,   0x001a),  //  86: 0000 0000 0101 0x
        VLC(       0,   0x0019), VLC(       0,   0x0018),  //  87: 0000 0000 0101 1x
        VLC(       0,   0x0017), VLC(       0,   0x0016),  //  88: 0000 0000 0110 0x
        VLC(       0,   0x0015), VLC(       0,   0x0014),  //  89: 0000 0000 0110 1x
        VLC(       0,   0x0013), VLC(       0,   0x0012),  //  90: 0000 0000 0111 0x
        VLC(       0,   0x0011), VLC(       0,   0x0010),  //  91: 0000 0000 0111 1x
        VLC(104 << 1,        0), VLC(105 << 1,        0),  //  92: 0000 0000 0001 00x
        VLC(106 << 1,        0), VLC(107 << 1,        0),  //  93: 0000 0000 0001 01x
        VLC(108 << 1,        0), VLC(109 << 1,        0),  //  94: 0000 0000 0001 10x
        VLC(110 << 1,        0), VLC(111 << 1,        0),  //  95: 0000 0000 0001 11x
        VLC(       0,   0x0028), VLC(       0,   0x0027),  //  96: 0000 0000 0010 00x
        VLC(       0,   0x0026), VLC(       0,   0x0025),  //  97: 0000 0000 0010 01x
        VLC(       0,   0x0024), VLC(       0,   0x0023),  //  98: 0000 0000 0010 10x
        VLC(       0,   0x0022), VLC(       0,   0x0021),  //  99: 0000 0000 0010 11x
        VLC(       0,   0x0020), VLC(       0,   0x010e),  // 100: 0000 0000 0011 00x
        VLC(       0,   0x010d), VLC(       0,   0x010c),  // 101: 0000 0000 0011 01x
        VLC(       0,   0x010b), VLC(       0,   0x010a),  // 102: 0000 0000 0011 10x
        VLC(       0,   0x0109), VLC(       0,   0x0108),  // 103: 0000 0000 0011 11x
        VLC(       0,   0x0112), VLC(       0,   0x0111),  // 104: 0000 0000 0001 000x
        VLC(       0,   0x0110), VLC(       0,   0x010f),  // 105: 0000 0000 0001 001x
        VLC(       0,   0x0603), VLC(       0,   0x1002),  // 106: 0000 0000 0001 010x
        VLC(       0,   0x0f02), VLC(       0,   0x0e02),  // 107: 0000 0000 0001 011x
        VLC(       0,   0x0d02), VLC(       0,   0x0c02),  // 108: 0000 0000 0001 100x
        VLC(       0,   0x0b02), VLC(       0,   0x1f01),  // 109: 0000 0000 0001 101x
        VLC(       0,   0x1e01), VLC(       0,   0x1d01),  // 110: 0000 0000 0001 110x
        VLC(       0,   0x1c01), VLC(       0,   0x1b01),  // 111: 0000 0000 0001 111x
    ]

    static let macroblockAddressIncrementTable = VLCTable(macroblockAddressIncrement)
    static let codeBlockPatternTable = VLCTable(codeBlockPattern)
    static let motionTable = VLCTable(motion)
    static let dctSizeLuminanceTable = VLCTable(dctSizeLuminance)
    static let dctSizeChrominanceTable = VLCTable(dctSizeChrominance)
    static let dctCoeffTable = VLCTable(dctCoeff)

    /**
     Macroblock type tables by picture type
     */
    static let macroblockTypeTables = [
        VLCTable([VLC(-1, 0), VLC(-1, 0)]),
        VLCTable(macroblockTypeIntra),
        VLCTable(macroblockTypePredictive),
        VLCTable(macroblockTypeB)
    ]
}

/**
 Motion vector state for one prediction direction
 */
struct Motion {
    var fullPx: Bool = false
    var isSet: Bool = false
    var rSize: Int = 0
    var h: Int = 0
    var v: Int = 0
}

/**
 Decodes MPEG-1 Video ("mpeg1") data into raw YCrCb frames.
 */
final class VideoDecoder {
    let buffer: Buffer

    /**
     Frames per second, 0 if not known yet.
     */
    private(set) var framerate: Double = 0.0

    /**
     Height of a pixel divided by its width, 1 for square pixels. 0 if not
     known yet.
     */
    private(set) var pixelAspectRatio: Double = 0.0

    private var currentTime: Double = 0.0
    private var framesDecoded: Int = 0
    private var width: Int = 0
    private var height: Int = 0
    private var mbWidth: Int = 0
    private var mbHeight: Int = 0
    private var mbSize: Int = 0

    private var lumaWidth: Int = 0
    private var lumaHeight: Int = 0

    private var chromaWidth: Int = 0
    private var chromaHeight: Int = 0

    private var startCode: UInt8? = nil
    private var pictureType: Int = 0

    private var motionForward = Motion()
    private var motionBackward = Motion()

    private var hasSequenceHeader: Bool = false

    private var quantizerScale: Int = 0
    private var sliceBegin: Bool = false
    private var macroblockAddress: Int = 0

    private var mbRow: Int = 0
    private var mbCol: Int = 0

    private var macroblockType: Int = 0
    private var macroblockIntra: Bool = false

    private var dcPredictor: [Int] = [0, 0, 0]

    private var frameCurrent: Frame! = nil
    private var frameForward: Frame! = nil
    private var frameBackward: Frame! = nil

    private let blockData: UnsafeMutablePointer<Int>
    private let idctOutput: UnsafeMutablePointer<Int>
    private let intraQuantMatrix: UnsafeMutablePointer<Int>
    private let nonIntraQuantMatrix: UnsafeMutablePointer<Int>
    private let zigZag: UnsafeMutablePointer<Int>
    private let premultiplierMatrix: UnsafeMutablePointer<Int>

    private var hasReferenceFrame: Bool = false

    // VLC tables, kept by the decoder for fast access
    private let macroblockAddressIncrementTable = VideoConsts.macroblockAddressIncrementTable
    private let macroblockTypeTables = VideoConsts.macroblockTypeTables
    private let codeBlockPatternTable = VideoConsts.codeBlockPatternTable
    private let motionTable = VideoConsts.motionTable
    private let dctSizeLuminanceTable = VideoConsts.dctSizeLuminanceTable
    private let dctSizeChrominanceTable = VideoConsts.dctSizeChrominanceTable
    private let dctCoeffTable = VideoConsts.dctCoeffTable

    // Number of reference frames decoded since the start or a rewind, up to 2
    private var referenceFrameCount: Int = 0

    // Whether the last picture was decoded, i.e. had a supported type
    private var pictureDecoded: Bool = false

    /**
     "No delay" mode. When enabled, the decoder assumes that the video does
     *not* contain any B-Frames. This is useful for reducing lag when
     streaming.
     */
    var noDelay: Bool = false

    /**
     Creates a video decoder reading from `buffer`. This also attempts to
     decode the sequence header.
     */
    init(buffer: Buffer) {
        self.buffer = buffer

        self.blockData = UnsafeMutablePointer<Int>.allocate(capacity: 64)
        self.blockData.initialize(repeating: 0, count: 64)
        self.idctOutput = UnsafeMutablePointer<Int>.allocate(capacity: 64)
        self.idctOutput.initialize(repeating: 0, count: 64)
        self.intraQuantMatrix = UnsafeMutablePointer<Int>.allocate(capacity: 64)
        self.intraQuantMatrix.initialize(repeating: 0, count: 64)
        self.nonIntraQuantMatrix = UnsafeMutablePointer<Int>.allocate(capacity: 64)
        self.nonIntraQuantMatrix.initialize(repeating: 0, count: 64)
        self.zigZag = UnsafeMutablePointer<Int>.allocate(capacity: 64)
        self.premultiplierMatrix = UnsafeMutablePointer<Int>.allocate(capacity: 64)
        for i in 0..<64 {
            self.zigZag[i] = VideoConsts.zigZag[i]
            self.premultiplierMatrix[i] = VideoConsts.premultiplierMatrix[i]
        }

        // Attempt to decode the sequence header
        self.startCode = self.buffer.findStartCode(code: VideoStartCodes.sequence)
        if self.startCode != nil {
            _ = self.decodeSequenceHeader()
        }
    }

    deinit {
        self.blockData.deallocate()
        self.idctOutput.deallocate()
        self.intraQuantMatrix.deallocate()
        self.nonIntraQuantMatrix.deallocate()
        self.zigZag.deallocate()
        self.premultiplierMatrix.deallocate()
    }

    /**
     Whether a sequence header was found, so dimensions and framerate are
     known. This attempts to decode the header if not present yet.
     */
    var hasHeader: Bool {
        if self.hasSequenceHeader {
            return true
        }

        if self.startCode != VideoStartCodes.sequence {
            self.startCode = self.buffer.findStartCode(code: VideoStartCodes.sequence)
        }
        if self.startCode == nil {
            return false
        }

        return self.decodeSequenceHeader()
    }

    /**
     Display width, 0 if not known yet.
     */
    var displayWidth: Int {
        return self.hasHeader ? self.width : 0
    }

    /**
     Display height, 0 if not known yet.
     */
    var displayHeight: Int {
        return self.hasHeader ? self.height : 0
    }

    /**
     Current internal time in seconds. Setting it is only useful when the
     underlying buffer is manipulated and a correct time has to be enforced.
     */
    var time: Double {
        get {
            return self.currentTime
        }
        set {
            self.framesDecoded = Int((self.framerate * newValue).rounded())
            self.currentTime = newValue
        }
    }

    /**
     Whether the underlying buffer has ended. Cleared on rewind.
     */
    var hasEnded: Bool {
        return self.buffer.hasEnded
    }

    func rewind() {
        self.buffer.rewind()
        self.currentTime = 0
        self.framesDecoded = 0
        self.hasReferenceFrame = false
        self.referenceFrameCount = 0
        self.startCode = nil
    }

    /**
     Decodes one frame and advances the internal time by 1/framerate seconds.
     Returns nil if there is not enough data. The returned frame is only valid
     until the next call of this function.
     */
    func decode() -> Frame? {
        if !self.hasHeader {
            return nil
        }

        var frame: Frame? = nil
        repeat {
            if self.startCode != VideoStartCodes.picture {
                self.startCode = self.buffer.findStartCode(code: VideoStartCodes.picture)

                if self.startCode == nil {
                    // If we reached the end of the file, the last reference
                    // frame has not been returned yet - it is only returned
                    // once the next reference frame is decoded. This is also
                    // the case when it was followed by B-frames.
                    if self.hasReferenceFrame &&
                        !self.noDelay &&
                        self.buffer.hasEnded {
                        self.hasReferenceFrame = false
                        frame = self.frameBackward
                        break
                    }

                    return nil
                }
            }

            // Make sure we have a full picture in the buffer before attempting
            // to decode it. Sadly, this can only be done by seeking for the
            // start code of the next picture. Also, if we didn't find the start
            // code for the next picture, but the source has ended, we assume
            // that this last picture is in the buffer.
            if self.buffer.hasStartCode(code: VideoStartCodes.picture) == nil &&
                !self.buffer.hasEnded {
                return nil
            }
            if self.buffer.discardsReadBytes {
                self.buffer.discardReadBytes()
            }

            self.decodePicture()

            if !self.pictureDecoded {
                // Unsupported picture, continue with the next one
                continue
            }

            let isReference = self.pictureType != PictureTypes.b
            if isReference && self.referenceFrameCount < 2 {
                self.referenceFrameCount += 1
            }

            if self.noDelay {
                frame = self.frameBackward
            } else if !isReference {
                // B-pictures are predicted from the previous and the next
                // reference frame. Right after a rewind or seek the previous
                // one is missing (open GOP), so the picture can not be
                // decoded correctly - skip it.
                if self.referenceFrameCount >= 2 {
                    frame = self.frameCurrent
                }
            } else if self.hasReferenceFrame {
                frame = self.frameForward
            } else {
                self.hasReferenceFrame = true
            }
        } while frame == nil

        guard let decodedFrame = frame else {
            return nil
        }

        decodedFrame.time = self.currentTime
        self.framesDecoded += 1
        self.currentTime = Double(self.framesDecoded) / self.framerate

        return decodedFrame
    }

    private func decodeSequenceHeader() -> Bool {
        let maxHeaderSize = 64 + 2 * 64 * 8 // 64 bit header + 2x 64 byte matrix
        if !self.buffer.has(maxHeaderSize) {
            return false
        }

        self.width = self.buffer.read(12)
        self.height = self.buffer.read(12)

        if self.width <= 0 || self.height <= 0 {
            return false
        }

        // Get pixel aspect ratio
        var pixelAspectRatioCode = self.buffer.read(4) - 1
        if pixelAspectRatioCode < 0 {
            pixelAspectRatioCode = 0
        }
        let parLast = VideoConsts.pixelAspectRatio.count - 1
        if pixelAspectRatioCode > parLast {
            pixelAspectRatioCode = parLast
        }
        self.pixelAspectRatio = VideoConsts.pixelAspectRatio[pixelAspectRatioCode]

        // Get frame rate
        self.framerate = VideoConsts.pictureRate[self.buffer.read(4)]

        // Skip bit_rate, marker, buffer_size and constrained bit
        self.buffer.skip(18 + 1 + 10 + 1)

        // Load custom intra quant matrix?
        if self.buffer.read(1) != 0 {
            for i in 0..<64 {
                let idx = VideoConsts.zigZag[i]
                self.intraQuantMatrix[idx] = self.buffer.read(8)
            }
        } else {
            for i in 0..<64 {
                self.intraQuantMatrix[i] = Int(VideoConsts.intraQuantMatrix[i])
            }
        }

        // Load custom non intra quant matrix?
        if self.buffer.read(1) != 0 {
            for i in 0..<64 {
                let idx = VideoConsts.zigZag[i]
                self.nonIntraQuantMatrix[idx] = self.buffer.read(8)
            }
        } else {
            for i in 0..<64 {
                self.nonIntraQuantMatrix[i] = Int(VideoConsts.nonIntraQuantMatrix[i])
            }
        }

        self.mbWidth = (self.width + 15) >> 4
        self.mbHeight = (self.height + 15) >> 4
        self.mbSize = self.mbWidth * self.mbHeight

        self.lumaWidth = self.mbWidth << 4
        self.lumaHeight = self.mbHeight << 4

        self.chromaWidth = self.mbWidth << 3
        self.chromaHeight = self.mbHeight << 3

        // Allocate the 3 frames needed for prediction
        self.frameCurrent = self.createFrame()
        self.frameForward = self.createFrame()
        self.frameBackward = self.createFrame()

        self.hasSequenceHeader = true
        return true
    }

    private func createFrame() -> Frame {
        return Frame(width: self.width, height: self.height, lumaWidth: self.lumaWidth, lumaHeight: self.lumaHeight)
    }

    private func decodePicture() {
        self.pictureDecoded = false
        self.buffer.skip(10) // skip temporalReference
        self.pictureType = self.buffer.read(3)
        self.buffer.skip(16) // skip vbv_delay

        // D frames or unknown coding type - continue with the next picture
        if self.pictureType <= 0 || self.pictureType > PictureTypes.b {
            self.startCode = nil
            return
        }

        // Forward full_px, f_code
        if self.pictureType == PictureTypes.predictive || self.pictureType == PictureTypes.b {
            self.motionForward.fullPx = self.buffer.read(1) != 0
            let fCode = self.buffer.read(3)
            if fCode == 0 {
                // Ignore picture with zero f_code
                self.startCode = nil
                return
            }
            self.motionForward.rSize = fCode - 1
        }

        // Backward full_px, f_code
        if self.pictureType == PictureTypes.b {
            self.motionBackward.fullPx = self.buffer.read(1) != 0
            let fCode = self.buffer.read(3)
            if fCode == 0 {
                // Ignore picture with zero f_code
                self.startCode = nil
                return
            }
            self.motionBackward.rSize = fCode - 1
        }

        self.pictureDecoded = true

        let frameTemp = self.frameForward
        if self.pictureType == PictureTypes.intra || self.pictureType == PictureTypes.predictive {
            self.frameForward = self.frameBackward
        }

        // Find first slice start code; skip extension and user data
        repeat {
            self.startCode = self.buffer.nextStartCode()
        } while self.startCode == VideoStartCodes.extensionData || self.startCode == VideoStartCodes.userData

        // Decode all slices
        while let code = self.startCode, VideoStartCodes.isSlice(code) {
            self.decodeSlice(Int(code))
            if self.macroblockAddress >= self.mbSize - 1 {
                break
            }
            self.startCode = self.buffer.nextStartCode()
        }

        // If this is a reference picture rotate the prediction pointers
        if self.pictureType == PictureTypes.intra || self.pictureType == PictureTypes.predictive {
            self.frameBackward = self.frameCurrent
            self.frameCurrent = frameTemp
        }
    }

    private func decodeSlice(_ slice: Int) {
        self.sliceBegin = true
        self.macroblockAddress = (slice - 1) * self.mbWidth - 1

        // Reset motion vectors and DC predictors
        self.motionBackward.h = 0
        self.motionForward.h = 0
        self.motionBackward.v = 0
        self.motionForward.v = 0
        self.dcPredictor[0] = 128
        self.dcPredictor[1] = 128
        self.dcPredictor[2] = 128

        self.quantizerScale = self.buffer.read(5)

        // Skip extra
        while self.buffer.read(1) != 0 {
            self.buffer.skip(8)
        }

        repeat {
            self.decodeMacroblock()
        } while self.macroblockAddress < self.mbSize - 1 && self.buffer.peekNonZero(23)
    }

    private func decodeMacroblock() {
        // Decode increment
        var increment = 0
        var t = self.buffer.readVLC(self.macroblockAddressIncrementTable)

        while t == 34 {
            // macroblock_stuffing
            t = self.buffer.readVLC(self.macroblockAddressIncrementTable)
        }
        while t == 35 {
            // macroblock_escape
            increment += 33
            t = self.buffer.readVLC(self.macroblockAddressIncrementTable)
        }
        increment += t

        // Process any skipped macroblocks
        if self.sliceBegin {
            // The first increment of each slice is relative to beginning of the
            // previous row, not the previous macroblock
            self.sliceBegin = false
            self.macroblockAddress += increment
        } else {
            if self.macroblockAddress + increment >= self.mbSize {
                return // invalid
            }
            if increment > 1 {
                // Skipped macroblocks reset DC predictors
                self.dcPredictor[0] = 128
                self.dcPredictor[1] = 128
                self.dcPredictor[2] = 128

                // Skipped macroblocks in P-pictures reset motion vectors
                if self.pictureType == PictureTypes.predictive {
                    self.motionForward.h = 0
                    self.motionForward.v = 0
                }
            }

            // Predict skipped macroblocks
            while increment > 1 {
                self.macroblockAddress += 1
                self.mbRow = self.macroblockAddress / self.mbWidth
                self.mbCol = self.macroblockAddress % self.mbWidth

                self.predictMacroblock()
                increment -= 1
            }
            self.macroblockAddress += 1
        }

        self.mbRow = self.macroblockAddress / self.mbWidth
        self.mbCol = self.macroblockAddress % self.mbWidth

        if self.mbCol < 0 || self.mbRow < 0 || self.mbCol >= self.mbWidth || self.mbRow >= self.mbHeight {
            return // corrupt stream
        }

        // Process the current macroblock
        let table = self.macroblockTypeTables[self.pictureType]
        self.macroblockType = self.buffer.readVLC(table)

        self.macroblockIntra = (self.macroblockType & 0x01) != 0
        self.motionForward.isSet = (self.macroblockType & 0x08) != 0
        self.motionBackward.isSet = (self.macroblockType & 0x04) != 0

        // Quantizer scale
        if (self.macroblockType & 0x10) != 0 {
            self.quantizerScale = self.buffer.read(5)
        }

        if self.macroblockIntra {
            // Intra-coded macroblocks reset motion vectors
            self.motionBackward.h = 0
            self.motionForward.h = 0
            self.motionBackward.v = 0
            self.motionForward.v = 0
        } else {
            // Non-intra macroblocks reset DC predictors
            self.dcPredictor[0] = 128
            self.dcPredictor[1] = 128
            self.dcPredictor[2] = 128

            self.decodeMotionVectors()
            self.predictMacroblock()
        }

        // Decode blocks
        let cbp = ((self.macroblockType & 0x02) != 0)
            ? self.buffer.readVLC(self.codeBlockPatternTable)
            : (self.macroblockIntra ? 0x3F : 0)

        var mask = 0x20
        for block in 0..<6 {
            if (cbp & mask) != 0 {
                self.decodeBlock(block)
            }
            mask >>= 1
        }
    }

    private func decodeMotionVectors() {
        // Forward
        if self.motionForward.isSet {
            let rSize = self.motionForward.rSize
            self.motionForward.h = self.decodeMotionVector(rSize: rSize, motion: self.motionForward.h)
            self.motionForward.v = self.decodeMotionVector(rSize: rSize, motion: self.motionForward.v)
        } else if self.pictureType == PictureTypes.predictive {
            // No motion information in P-picture, reset vectors
            self.motionForward.h = 0
            self.motionForward.v = 0
        }

        if self.motionBackward.isSet {
            let rSize = self.motionBackward.rSize
            self.motionBackward.h = self.decodeMotionVector(rSize: rSize, motion: self.motionBackward.h)
            self.motionBackward.v = self.decodeMotionVector(rSize: rSize, motion: self.motionBackward.v)
        }
    }

    private func decodeMotionVector(rSize: Int, motion: Int) -> Int {
        let fscale = 1 << rSize
        let mCode = self.buffer.readVLC(self.motionTable)
        var d: Int

        if mCode != 0 && fscale != 1 {
            let r = self.buffer.read(rSize)
            d = ((abs(mCode) - 1) << rSize) + r + 1
            if mCode < 0 {
                d = -d
            }
        } else {
            d = mCode
        }

        var motion = motion + d
        if motion > (fscale << 4) - 1 {
            motion -= fscale << 5
        } else if motion < -(fscale << 4) {
            motion += fscale << 5
        }

        return motion
    }

    private func predictMacroblock() {
        var fwH = self.motionForward.h
        var fwV = self.motionForward.v

        if self.motionForward.fullPx {
            fwH <<= 1
            fwV <<= 1
        }

        if self.pictureType == PictureTypes.b {
            var bwH = self.motionBackward.h
            var bwV = self.motionBackward.v

            if self.motionBackward.fullPx {
                bwH <<= 1
                bwV <<= 1
            }

            if self.motionForward.isSet {
                self.copyMacroblock(from: self.frameForward, motionH: fwH, motionV: fwV)
                if self.motionBackward.isSet {
                    self.interpolateMacroblock(from: self.frameBackward, motionH: bwH, motionV: bwV)
                }
            } else {
                self.copyMacroblock(from: self.frameBackward, motionH: bwH, motionV: bwV)
            }
        } else {
            self.copyMacroblock(from: self.frameForward, motionH: fwH, motionV: fwV)
        }
    }

    private func copyMacroblock(from s: Frame, motionH: Int, motionV: Int) {
        let d = self.frameCurrent!
        self.processMacroblock(s.y.data, d.y.data, motionH, motionV, 16, false)
        self.processMacroblock(s.cr.data, d.cr.data, motionH / 2, motionV / 2, 8, false)
        self.processMacroblock(s.cb.data, d.cb.data, motionH / 2, motionV / 2, 8, false)
    }

    private func interpolateMacroblock(from s: Frame, motionH: Int, motionV: Int) {
        let d = self.frameCurrent!
        self.processMacroblock(s.y.data, d.y.data, motionH, motionV, 16, true)
        self.processMacroblock(s.cr.data, d.cr.data, motionH / 2, motionV / 2, 8, true)
        self.processMacroblock(s.cb.data, d.cb.data, motionH / 2, motionV / 2, 8, true)
    }

    private func processMacroblock(_ s: UnsafeMutablePointer<UInt8>, _ d: UnsafeMutablePointer<UInt8>, _ motionH: Int, _ motionV: Int, _ blockSize: Int, _ interpolate: Bool) {
        let dw = self.mbWidth * blockSize

        let hp = motionH >> 1
        let vp = motionV >> 1
        let oddH = (motionH & 1) == 1
        let oddV = (motionV & 1) == 1

        var si = ((self.mbRow * blockSize) + vp) * dw + (self.mbCol * blockSize) + hp
        var di = (self.mbRow * dw + self.mbCol) * blockSize

        let maxAddress = dw * (self.mbHeight * blockSize - blockSize + 1) - blockSize
        if si < 0 || di < 0 || si > maxAddress || di > maxAddress {
            return // corrupt video
        }

        // The block (and the neighbours used for interpolation) must lie
        // within the planes
        let planeSize = dw * self.mbHeight * blockSize
        let lastSource = si + (blockSize - 1) * dw + (blockSize - 1) + (oddV ? dw : 0) + (oddH ? 1 : 0)
        let lastDestination = di + (blockSize - 1) * dw + (blockSize - 1)
        if lastSource >= planeSize || lastDestination >= planeSize {
            return // corrupt video
        }

        let scan = dw - blockSize
        let end = di + blockSize * dw

        // The loops are written out for every case, with while loops, to keep
        // them fast in unoptimized builds as well
        switch (interpolate, oddH, oddV) {
        case (false, false, false):
            while di < end {
                memcpy(d + di, s + si, blockSize)
                si += dw
                di += dw
            }
        case (false, false, true):
            while di < end {
                let rowEnd = di + blockSize
                while di < rowEnd {
                    d[di] = UInt8(truncatingIfNeeded: (Int(s[si]) + Int(s[si + dw]) + 1) >> 1)
                    si += 1
                    di += 1
                }
                si += scan
                di += scan
            }
        case (false, true, false):
            while di < end {
                let rowEnd = di + blockSize
                while di < rowEnd {
                    d[di] = UInt8(truncatingIfNeeded: (Int(s[si]) + Int(s[si + 1]) + 1) >> 1)
                    si += 1
                    di += 1
                }
                si += scan
                di += scan
            }
        case (false, true, true):
            while di < end {
                let rowEnd = di + blockSize
                while di < rowEnd {
                    d[di] = UInt8(truncatingIfNeeded: (Int(s[si]) + Int(s[si + 1]) + Int(s[si + dw]) + Int(s[si + dw + 1]) + 2) >> 2)
                    si += 1
                    di += 1
                }
                si += scan
                di += scan
            }
        case (true, false, false):
            while di < end {
                let rowEnd = di + blockSize
                while di < rowEnd {
                    d[di] = UInt8(truncatingIfNeeded: (Int(d[di]) + Int(s[si]) + 1) >> 1)
                    si += 1
                    di += 1
                }
                si += scan
                di += scan
            }
        case (true, false, true):
            while di < end {
                let rowEnd = di + blockSize
                while di < rowEnd {
                    let value = (Int(s[si]) + Int(s[si + dw]) + 1) >> 1
                    d[di] = UInt8(truncatingIfNeeded: (Int(d[di]) + value + 1) >> 1)
                    si += 1
                    di += 1
                }
                si += scan
                di += scan
            }
        case (true, true, false):
            while di < end {
                let rowEnd = di + blockSize
                while di < rowEnd {
                    let value = (Int(s[si]) + Int(s[si + 1]) + 1) >> 1
                    d[di] = UInt8(truncatingIfNeeded: (Int(d[di]) + value + 1) >> 1)
                    si += 1
                    di += 1
                }
                si += scan
                di += scan
            }
        case (true, true, true):
            while di < end {
                let rowEnd = di + blockSize
                while di < rowEnd {
                    let value = (Int(s[si]) + Int(s[si + 1]) + Int(s[si + dw]) + Int(s[si + dw + 1]) + 2) >> 2
                    d[di] = UInt8(truncatingIfNeeded: (Int(d[di]) + value + 1) >> 1)
                    si += 1
                    di += 1
                }
                si += scan
                di += scan
            }
        }
    }

    private func decodeBlock(_ block: Int) {
        var n = 0
        let quantMatrix: UnsafeMutablePointer<Int>
        let blockData = self.blockData

        // Decode DC coefficient of intra-coded blocks
        if self.macroblockIntra {
            // DC prediction
            let planeIndex = block > 3 ? block - 3 : 0
            let predictor = self.dcPredictor[planeIndex]
            let dctSize = self.buffer.readVLC(planeIndex == 0 ? self.dctSizeLuminanceTable : self.dctSizeChrominanceTable)

            // Read DC coeff
            if dctSize > 0 {
                let differential = self.buffer.read(dctSize)
                if (differential & (1 << (dctSize - 1))) != 0 {
                    blockData[0] = predictor + differential
                } else {
                    blockData[0] = predictor + (-(1 << dctSize) | (differential + 1))
                }
            } else {
                blockData[0] = predictor
            }

            // Save predictor value
            self.dcPredictor[planeIndex] = blockData[0]

            // Dequantize + premultiply
            blockData[0] <<= (3 + 5)

            quantMatrix = self.intraQuantMatrix
            n = 1
        } else {
            quantMatrix = self.nonIntraQuantMatrix
        }

        // Decode AC coefficients (+DC for non-intra)
        let buffer = self.buffer
        let dctCoeffTable = self.dctCoeffTable
        let zigZag = self.zigZag
        let premultiplierMatrix = self.premultiplierMatrix
        let intra = self.macroblockIntra
        let quantizerScale = self.quantizerScale
        var level = 0
        while true {
            var run = 0
            let coeff = buffer.readVLC(dctCoeffTable)

            if coeff == 0x0001 && n > 0 && buffer.readBit() == 0 {
                // end_of_block
                break
            }
            if coeff == 0xFFFF {
                // escape
                run = buffer.read(6)
                level = buffer.read(8)
                if level == 0 {
                    level = buffer.read(8)
                } else if level == 128 {
                    level = buffer.read(8) - 256
                } else if level > 128 {
                    level = level - 256
                }
            } else {
                run = coeff >> 8
                level = coeff & 0xFF
                if buffer.readBit() != 0 {
                    level = -level
                }
            }

            n += run
            if n < 0 || n >= 64 {
                // invalid
                VideoDecoder.clear(blockData)
                return
            }

            let deZigZagged = zigZag[n]
            n += 1

            // Dequantize, oddify, clip
            level <<= 1
            if !intra {
                level += (level < 0 ? -1 : 1)
            }
            level = (level * quantizerScale * quantMatrix[deZigZagged]) >> 4
            if (level & 1) == 0 {
                level -= level > 0 ? 1 : -1
            }
            if level > 2047 {
                level = 2047
            } else if level < -2048 {
                level = -2048
            }

            // Save premultiplied coefficient
            blockData[deZigZagged] = level * premultiplierMatrix[deZigZagged]
        }

        // Move block to its place
        let d: UnsafeMutablePointer<UInt8>
        let dw: Int
        var di: Int

        if block < 4 {
            d = self.frameCurrent.y.data
            dw = self.lumaWidth
            di = (self.mbRow * self.lumaWidth + self.mbCol) << 4
            if (block & 1) != 0 {
                di += 8
            }
            if (block & 2) != 0 {
                di += self.lumaWidth << 3
            }
        } else {
            d = (block == 4) ? self.frameCurrent.cb.data : self.frameCurrent.cr.data
            dw = self.chromaWidth
            di = ((self.mbRow * self.lumaWidth) << 2) + (self.mbCol << 3)
        }

        let s = blockData
        let scan = dw - 8
        let end = di + 8 * dw
        var si = 0
        if self.macroblockIntra {
            // Overwrite (no prediction)
            if n == 1 {
                let clamped = Frame.clamp((s[0] + 128) >> 8)
                while di < end {
                    let rowEnd = di + 8
                    while di < rowEnd {
                        d[di] = clamped
                        di += 1
                    }
                    di += scan
                }
                s[0] = 0
            } else {
                let o = self.idctOutput
                VideoDecoder.idct(s, o)
                while di < end {
                    let rowEnd = di + 8
                    while di < rowEnd {
                        d[di] = Frame.clamp(o[si])
                        si += 1
                        di += 1
                    }
                    di += scan
                }
                VideoDecoder.clearCoefficients(s, count: n, zigZag: zigZag)
            }
        } else {
            // Add data to the predicted macroblock
            if n == 1 {
                let value = (s[0] + 128) >> 8
                while di < end {
                    let rowEnd = di + 8
                    while di < rowEnd {
                        d[di] = Frame.clamp(Int(d[di]) + value)
                        di += 1
                    }
                    di += scan
                }
                s[0] = 0
            } else {
                let o = self.idctOutput
                VideoDecoder.idct(s, o)
                while di < end {
                    let rowEnd = di + 8
                    while di < rowEnd {
                        d[di] = Frame.clamp(Int(d[di]) + o[si])
                        si += 1
                        di += 1
                    }
                    di += scan
                }
                VideoDecoder.clearCoefficients(s, count: n, zigZag: zigZag)
            }
        }
    }

    /**
     Inverse DCT of the coefficients in `block` into `out`. `block` is not
     modified.
     */
    private static func idct(_ block: UnsafeMutablePointer<Int>, _ out: UnsafeMutablePointer<Int>) {
        // Transform columns
        var i = 0
        while i < 8 {
            let b1 = block[4 * 8 + i]
            let b3 = block[2 * 8 + i] + block[6 * 8 + i]
            let b4 = block[5 * 8 + i] - block[3 * 8 + i]
            let tmp1 = block[1 * 8 + i] + block[7 * 8 + i]
            let tmp2 = block[3 * 8 + i] + block[5 * 8 + i]
            let b6 = block[1 * 8 + i] - block[7 * 8 + i]
            let b7 = tmp1 + tmp2
            let m0 = block[0 * 8 + i]
            let x4 = ((b6 * 473 - b4 * 196 + 128) >> 8) - b7
            let x0 = x4 - (((tmp1 - tmp2) * 362 + 128) >> 8)
            let x1 = m0 - b1
            let x2 = (((block[2 * 8 + i] - block[6 * 8 + i]) * 362 + 128) >> 8) - b3
            let x3 = m0 + b1
            let y3 = x1 + x2
            let y4 = x3 + b3
            let y5 = x1 - x2
            let y6 = x3 - b3
            let y7 = -x0 - ((b4 * 473 + b6 * 196 + 128) >> 8)
            out[0 * 8 + i] = b7 + y4
            out[1 * 8 + i] = x4 + y3
            out[2 * 8 + i] = y5 - x0
            out[3 * 8 + i] = y6 - y7
            out[4 * 8 + i] = y6 + y7
            out[5 * 8 + i] = x0 + y5
            out[6 * 8 + i] = y3 - x4
            out[7 * 8 + i] = y4 - b7
            i += 1
        }

        // Transform rows
        i = 0
        while i < 64 {
            let b1 = out[4 + i]
            let b3 = out[2 + i] + out[6 + i]
            let b4 = out[5 + i] - out[3 + i]
            let tmp1 = out[1 + i] + out[7 + i]
            let tmp2 = out[3 + i] + out[5 + i]
            let b6 = out[1 + i] - out[7 + i]
            let b7 = tmp1 + tmp2
            let m0 = out[0 + i]
            let x4 = ((b6 * 473 - b4 * 196 + 128) >> 8) - b7
            let x0 = x4 - (((tmp1 - tmp2) * 362 + 128) >> 8)
            let x1 = m0 - b1
            let x2 = (((out[2 + i] - out[6 + i]) * 362 + 128) >> 8) - b3
            let x3 = m0 + b1
            let y3 = x1 + x2
            let y4 = x3 + b3
            let y5 = x1 - x2
            let y6 = x3 - b3
            let y7 = -x0 - ((b4 * 473 + b6 * 196 + 128) >> 8)
            out[0 + i] = (b7 + y4 + 128) >> 8
            out[1 + i] = (x4 + y3 + 128) >> 8
            out[2 + i] = (y5 - x0 + 128) >> 8
            out[3 + i] = (y6 - y7 + 128) >> 8
            out[4 + i] = (y6 + y7 + 128) >> 8
            out[5 + i] = (x0 + y5 + 128) >> 8
            out[6 + i] = (y3 - x4 + 128) >> 8
            out[7 + i] = (y4 - b7 + 128) >> 8
            i += 8
        }
    }

    private static func clear(_ block: UnsafeMutablePointer<Int>) {
        memset(block, 0, 64 * MemoryLayout<Int>.stride)
    }

    /**
     Resets the coefficients of a block after use. Only the first `count`
     coefficients in zig-zag order can be set.
     */
    private static func clearCoefficients(_ block: UnsafeMutablePointer<Int>, count: Int, zigZag: UnsafeMutablePointer<Int>) {
        var i = 0
        while i < count {
            block[zigZag[i]] = 0
            i += 1
        }
    }

}

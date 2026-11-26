//
//  AudioDecoder.swift
//  mpeg
//
//  Created by Mackode - Bartlomiej Makowski on 06/09/2019.
//  Copyright © 2019 pl.mackode. All rights reserved.
//

// Based on kjmp2 by Martin J. Fiedler
// http://keyj.emphy.de/kjmp2/
import Foundation

/**
 Frame sync word - 11 bits set to 1 at the beginning of every frame header
 */
enum FrameTypes {
    static let sync: UInt16 = 0x7ff
}

/**
 MPEG audio version (only MPEG-1 is supported)
 */
enum MpegVersion {
    static let v2_5: UInt8 = 0x0
    static let v2: UInt8 = 0x2
    static let v1: UInt8 = 0x3
}

/**
 MPEG audio layer (only Layer II is supported)
 */
enum AudioLayer {
    static let layer3: UInt8 = 0x1
    static let layer2: UInt8 = 0x2
    static let layer1: UInt8 = 0x3
}

/**
 Channel mode
 */
enum AudioMode {
    static let stereo: UInt8 = 0x0
    static let jointStereo: UInt8 = 0x1
    static let dualChannel: UInt8 = 0x2
    static let mono: UInt8 = 0x3
}

/**
 * Quantizer lookup, step 2: bitrate class, sample rate -> B2 table idx, sblimit
 */
enum QuantTab {
    static let a: UInt8 = (27 | 64)   // Table 3-B.2a: high-rate, sblimit = 27
    static let b: UInt8 = (30 | 64)   // Table 3-B.2b: high-rate, sblimit = 30
    static let c: UInt8 = 8           // Table 3-B.2c:  low-rate, sblimit =  8
    static let d: UInt8 = 12          // Table 3-B.2d:  low-rate, sblimit = 12
}

/**
 Quantization class: number of steps, whether 3 samples are grouped into one
 code word and the number of bits per (grouped) sample
 */
struct QuantizerSpec {
    var levels: Int
    var group: Int
    var bits: Int
}

/**
 Lookup tables of the MP2 decoder
 */
class AudioConsts {
    /**
     Sample rates in Hz by samplerate_index
     */
    static let sampleRate: [UInt16] = [
        44100, 48000, 32000, 0, // MPEG-1
        22050, 24000, 16000, 0  // MPEG-2
    ]

    /**
     Bit rates in kbit/s by bitrate_index - 1
     */
    static let bitRate: [Int16] = [
        32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384, // MPEG-1
         8, 16, 24, 32, 40, 48,  56,  64,  80,  96, 112, 128, 144, 160  // MPEG-2
    ]

    /**
     Scale factor multipliers for scalefactor % 3
     */
    static let scalefactorBase: [Int] = [
        0x02000000, 0x01965FEA, 0x01428A30
    ]

    /**
     Synthesis window coefficients (D[i] of ISO 11172-3, scaled)
     */
    static let synthesisWindow: [Float] = [
             0.0,     -0.5,     -0.5,     -0.5,     -0.5,     -0.5,
            -0.5,     -1.0,     -1.0,     -1.0,     -1.0,     -1.5,
            -1.5,     -2.0,     -2.0,     -2.5,     -2.5,     -3.0,
            -3.5,     -3.5,     -4.0,     -4.5,     -5.0,     -5.5,
            -6.5,     -7.0,     -8.0,     -8.5,     -9.5,    -10.5,
           -12.0,    -13.0,    -14.5,    -15.5,    -17.5,    -19.0,
           -20.5,    -22.5,    -24.5,    -26.5,    -29.0,    -31.5,
           -34.0,    -36.5,    -39.5,    -42.5,    -45.5,    -48.5,
           -52.0,    -55.5,    -58.5,    -62.5,    -66.0,    -69.5,
           -73.5,    -77.0,    -80.5,    -84.5,    -88.0,    -91.5,
           -95.0,    -98.0,   -101.0,   -104.0,    106.5,    109.0,
           111.0,    112.5,    113.5,    114.0,    114.0,    113.5,
           112.0,    110.5,    107.5,    104.0,    100.0,     94.5,
            88.5,     81.5,     73.0,     63.5,     53.0,     41.5,
            28.5,     14.5,     -1.0,    -18.0,    -36.0,    -55.5,
           -76.5,    -98.5,   -122.0,   -147.0,   -173.5,   -200.5,
          -229.5,   -259.5,   -290.5,   -322.5,   -355.5,   -389.5,
          -424.0,   -459.5,   -495.5,   -532.0,   -568.5,   -605.0,
          -641.5,   -678.0,   -714.0,   -749.0,   -783.5,   -817.0,
          -849.0,   -879.5,   -908.5,   -935.0,   -959.5,   -981.0,
         -1000.5,  -1016.0,  -1028.5,  -1037.5,  -1042.5,  -1043.5,
         -1040.0,  -1031.5,   1018.5,   1000.0,    976.0,    946.5,
           911.0,    869.5,    822.0,    767.5,    707.0,    640.0,
           565.5,    485.0,    397.0,    302.5,    201.0,     92.5,
           -22.5,   -144.0,   -272.5,   -407.0,   -547.5,   -694.0,
          -846.0,  -1003.0,  -1165.0,  -1331.5,  -1502.0,  -1675.5,
         -1852.5,  -2031.5,  -2212.5,  -2394.0,  -2576.5,  -2758.5,
         -2939.5,  -3118.5,  -3294.5,  -3467.5,  -3635.5,  -3798.5,
         -3955.0,  -4104.5,  -4245.5,  -4377.5,  -4499.0,  -4609.5,
         -4708.0,  -4792.5,  -4863.5,  -4919.0,  -4958.0,  -4979.5,
         -4983.0,  -4967.5,  -4931.5,  -4875.0,  -4796.0,  -4694.5,
         -4569.5,  -4420.0,  -4246.0,  -4046.0,  -3820.0,  -3567.0,
          3287.0,   2979.5,   2644.0,   2280.5,   1888.0,   1467.5,
          1018.5,    541.0,     35.0,   -499.0,  -1061.0,  -1650.0,
         -2266.5,  -2909.0,  -3577.0,  -4270.0,  -4987.5,  -5727.5,
         -6490.0,  -7274.0,  -8077.5,  -8899.5,  -9739.0, -10594.5,
        -11464.5, -12347.0, -13241.0, -14144.5, -15056.0, -15973.5,
        -16895.5, -17820.0, -18744.5, -19668.0, -20588.0, -21503.0,
        -22410.5, -23308.5, -24195.0, -25068.5, -25926.5, -26767.0,
        -27589.0, -28389.0, -29166.5, -29919.0, -30644.5, -31342.0,
        -32009.5, -32645.0, -33247.0, -33814.5, -34346.0, -34839.5,
        -35295.0, -35710.0, -36084.5, -36417.5, -36707.5, -36954.0,
        -37156.5, -37315.0, -37428.0, -37496.0,  37519.0,  37496.0,
         37428.0,  37315.0,  37156.5,  36954.0,  36707.5,  36417.5,
         36084.5,  35710.0,  35295.0,  34839.5,  34346.0,  33814.5,
         33247.0,  32645.0,  32009.5,  31342.0,  30644.5,  29919.0,
         29166.5,  28389.0,  27589.0,  26767.0,  25926.5,  25068.5,
         24195.0,  23308.5,  22410.5,  21503.0,  20588.0,  19668.0,
         18744.5,  17820.0,  16895.5,  15973.5,  15056.0,  14144.5,
         13241.0,  12347.0,  11464.5,  10594.5,   9739.0,   8899.5,
          8077.5,   7274.0,   6490.0,   5727.5,   4987.5,   4270.0,
          3577.0,   2909.0,   2266.5,   1650.0,   1061.0,    499.0,
           -35.0,   -541.0,  -1018.5,  -1467.5,  -1888.0,  -2280.5,
         -2644.0,  -2979.5,   3287.0,   3567.0,   3820.0,   4046.0,
          4246.0,   4420.0,   4569.5,   4694.5,   4796.0,   4875.0,
          4931.5,   4967.5,   4983.0,   4979.5,   4958.0,   4919.0,
          4863.5,   4792.5,   4708.0,   4609.5,   4499.0,   4377.5,
          4245.5,   4104.5,   3955.0,   3798.5,   3635.5,   3467.5,
          3294.5,   3118.5,   2939.5,   2758.5,   2576.5,   2394.0,
          2212.5,   2031.5,   1852.5,   1675.5,   1502.0,   1331.5,
          1165.0,   1003.0,    846.0,    694.0,    547.5,    407.0,
           272.5,    144.0,     22.5,    -92.5,   -201.0,   -302.5,
          -397.0,   -485.0,   -565.5,   -640.0,   -707.0,   -767.5,
          -822.0,   -869.5,   -911.0,   -946.5,   -976.0,  -1000.0,
          1018.5,   1031.5,   1040.0,   1043.5,   1042.5,   1037.5,
          1028.5,   1016.0,   1000.5,    981.0,    959.5,    935.0,
           908.5,    879.5,    849.0,    817.0,    783.5,    749.0,
           714.0,    678.0,    641.5,    605.0,    568.5,    532.0,
           495.5,    459.5,    424.0,    389.5,    355.5,    322.5,
           290.5,    259.5,    229.5,    200.5,    173.5,    147.0,
           122.0,     98.5,     76.5,     55.5,     36.0,     18.0,
            1.0,    -14.5,    -28.5,    -41.5,    -53.0,    -63.5,
           -73.0,    -81.5,    -88.5,    -94.5,   -100.0,   -104.0,
          -107.5,   -110.5,   -112.0,   -113.5,   -114.0,   -114.0,
          -113.5,   -112.5,   -111.0,   -109.0,    106.5,    104.0,
           101.0,     98.0,     95.0,     91.5,     88.0,     84.5,
            80.5,     77.0,     73.5,     69.5,     66.0,     62.5,
            58.5,     55.5,     52.0,     48.5,     45.5,     42.5,
            39.5,     36.5,     34.0,     31.5,     29.0,     26.5,
            24.5,     22.5,     20.5,     19.0,     17.5,     15.5,
            14.5,     13.0,     12.0,     10.5,      9.5,      8.5,
             8.0,      7.0,      6.5,      5.5,      5.0,      4.5,
             4.0,      3.5,      3.5,      3.0,      2.5,      2.5,
             2.0,      2.0,      1.5,      1.5,      1.0,      1.0,
             1.0,      1.0,      0.5,      0.5,      0.5,      0.5,
             0.5,      0.5
    ]

    /**
     * Quantizer lookup, step 1: bitrate classes
     */
    static let quantLUTstep1: [[UInt8]] = [
        // 32, 48, 56, 64, 80, 96,112,128,160,192,224,256,320,384 <- bitrate
        [ 0,  0,  1,  1,  1,  2,  2,  2,  2,  2,  2,  2,  2,  2 ], // mono
        // 16, 24, 28, 32, 40, 48, 56, 64, 80, 96,112,128,160,192 <- bitrate / chan
        [ 0,  0,  0,  0,  0,  0,  1,  1,  1,  2,  2,  2,  2,  2 ] // stereo
    ]

    /**
     * Quantizer lookup, step 2: bitrate class, sample rate -> B2 table idx, sblimit
     */
    static let quantLUTstep2: [[UInt8]] = [
        // 44.1 kHz,  48 kHz,     32 kHz
        [ QuantTab.c, QuantTab.c, QuantTab.d ], // 32 - 48 kbit/sec/ch
        [ QuantTab.a, QuantTab.a, QuantTab.a ], // 56 - 80 kbit/sec/ch
        [ QuantTab.b, QuantTab.a, QuantTab.b ]  // 96+     kbit/sec/ch
    ]

    /**
     * Quantizer lookup, step 3: B2 table, subband -> nbal, row index
     * (upper 4 bits: nbal, lower 4 bits: row index)
     */
    static let quantLUTstep3: [[UInt8]] = [
        // Low-rate table (3-B.2c and 3-B.2d)
        [
            0x44,0x44,
            0x34,0x34,0x34,0x34,0x34,0x34,0x34,0x34,0x34,0x34
        ],
        // High-rate table (3-B.2a and 3-B.2b)
        [
            0x43,0x43,0x43,
            0x42,0x42,0x42,0x42,0x42,0x42,0x42,0x42,
            0x31,0x31,0x31,0x31,0x31,0x31,0x31,0x31,0x31,0x31,0x31,0x31,
            0x20,0x20,0x20,0x20,0x20,0x20,0x20
        ],
        // MPEG-2 LSR table (B.2 in ISO 13818-3)
        [
            0x45,0x45,0x45,0x45,
            0x34,0x34,0x34,0x34,0x34,0x34,0x34,
            0x24,0x24,0x24,0x24,0x24,0x24,0x24,0x24,0x24,0x24,
            0x24,0x24,0x24,0x24,0x24,0x24,0x24,0x24,0x24
        ]
    ]

    /**
     * Quantizer lookup, step 4: table row, allocation[] value -> quant table index
     */
    static let quantLUTstep4: [[UInt8]] = [
        [ 0, 1, 2, 17 ],
        [ 0, 1, 2,  3, 4, 5, 6, 17 ],
        [ 0, 1, 2,  3, 4, 5, 6,  7,  8,  9, 10, 11, 12, 13, 14, 17 ],
        [ 0, 1, 3,  5, 6, 7, 8,  9, 10, 11, 12, 13, 14, 15, 16, 17 ],
        [ 0, 1, 2,  4, 5, 6, 7,  8,  9, 10, 11, 12, 13, 14, 15, 17 ],
        [ 0, 1, 2,  3, 4, 5, 6,  7,  8,  9, 10, 11, 12, 13, 14, 15 ]
    ]

    /**
     * Quantizer classes, indexed by the result of step 4 - 1
     */
    static let quantTab: [QuantizerSpec] = [
        QuantizerSpec(levels:     3, group: 1, bits: 5), // 1
        QuantizerSpec(levels:     5, group: 1, bits: 7), // 2
        QuantizerSpec(levels:     7, group: 0, bits: 3), // 3
        QuantizerSpec(levels:    9, group: 1, bits: 10), // 4
        QuantizerSpec(levels:    15, group: 0, bits: 4), // 5
        QuantizerSpec(levels:    31, group: 0, bits: 5), // 6
        QuantizerSpec(levels:    63, group: 0, bits: 6), // 7
        QuantizerSpec(levels:   127, group: 0, bits: 7), // 8
        QuantizerSpec(levels:   255, group: 0, bits: 8), // 9
        QuantizerSpec(levels:   511, group: 0, bits: 9), // 10
        QuantizerSpec(levels:  1023, group: 0, bits: 10), // 11
        QuantizerSpec(levels:  2047, group: 0, bits: 11), // 12
        QuantizerSpec(levels:  4095, group: 0, bits: 12), // 13
        QuantizerSpec(levels:  8191, group: 0, bits: 13), // 14
        QuantizerSpec(levels: 16383, group: 0, bits: 14), // 15
        QuantizerSpec(levels: 32767, group: 0, bits: 15), // 16
        QuantizerSpec(levels: 65535, group: 0, bits: 16)  // 17
    ]

}

/**
 Decoded audio samples of one MP2 frame.

 Samples are stored as normalized (-1, 1) floats in two separate arrays - one
 for each channel. Mono streams have the same samples in both channels.
 */
struct Samples {
    static let perFrame = 1152

    var time: Double
    var count: Int
    var left: [Float]
    var right: [Float]

    /**
     Samples of both channels interleaved: left, right, left, right, ...
     */
    var interleaved: [Float] {
        var interleaved = [Float](repeating: 0, count: self.count * 2)
        for i in 0..<self.count {
            interleaved[i * 2] = self.left[i]
            interleaved[i * 2 + 1] = self.right[i]
        }
        return interleaved
    }
}

/**
 Decodes MPEG-1 Audio Layer II ("mp2") data into raw samples.
 */
final class AudioDecoder {
    let buffer: Buffer

    private var currentTime: Double = 0.0
    private var samplesDecoded: Int = 0
    private var samplerateIndex: Int = 3 // Indicates 0
    private var bitrateIndex: Int = 0
    private var version: Int = 0
    private var layer: Int = 0
    private var mode: Int = 0
    private var bound: Int = 0
    private var vPos: Int = 0
    private var nextFrameDataSize: Int = 0
    private var hasFrameHeader: Bool = false

    // [channel][subband]
    private var allocation: [QuantizerSpec?] = Array(repeating: nil, count: 2 * 32)
    private var scaleFactorInfo: [Int] = Array(repeating: 0, count: 2 * 32)
    // [channel][subband][part]
    private var scaleFactor: [Int] = Array(repeating: 0, count: 2 * 32 * 3)
    private let sample: UnsafeMutablePointer<Int>

    private let D: UnsafeMutablePointer<Float>
    private let V: UnsafeMutablePointer<Float>
    private let U: UnsafeMutablePointer<Float>
    private let left: UnsafeMutablePointer<Float>
    private let right: UnsafeMutablePointer<Float>

    /**
     Creates an audio decoder reading from `buffer`. This also attempts to
     decode the first frame header.
     */
    init(buffer: Buffer) {
        self.buffer = buffer

        self.sample = UnsafeMutablePointer<Int>.allocate(capacity: 2 * 32 * 3)
        self.sample.initialize(repeating: 0, count: 2 * 32 * 3)

        self.D = UnsafeMutablePointer<Float>.allocate(capacity: 1024)
        for i in 0..<512 {
            self.D[i] = AudioConsts.synthesisWindow[i]
            self.D[i + 512] = AudioConsts.synthesisWindow[i]
        }

        self.V = UnsafeMutablePointer<Float>.allocate(capacity: 2 * 1024)
        self.V.initialize(repeating: 0, count: 2 * 1024)
        self.U = UnsafeMutablePointer<Float>.allocate(capacity: 32)
        self.U.initialize(repeating: 0, count: 32)

        self.left = UnsafeMutablePointer<Float>.allocate(capacity: Samples.perFrame)
        self.left.initialize(repeating: 0, count: Samples.perFrame)
        self.right = UnsafeMutablePointer<Float>.allocate(capacity: Samples.perFrame)
        self.right.initialize(repeating: 0, count: Samples.perFrame)

        // Attempt to decode first header
        self.nextFrameDataSize = self.decodeHeader()
    }

    deinit {
        self.sample.deallocate()
        self.D.deallocate()
        self.V.deallocate()
        self.U.deallocate()
        self.left.deallocate()
        self.right.deallocate()
    }

    /**
     Whether a frame header was found, so the samplerate is known. This
     attempts to decode the header if not present yet.
     */
    var hasHeader: Bool {
        if self.hasFrameHeader {
            return true
        }

        self.nextFrameDataSize = self.decodeHeader()
        return self.hasFrameHeader
    }

    /**
     Samples per second, 0 if not known yet.
     */
    var samplerate: Int {
        return self.hasHeader ? Int(AudioConsts.sampleRate[self.samplerateIndex]) : 0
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
            self.samplesDecoded = Int((newValue * Double(AudioConsts.sampleRate[self.samplerateIndex])).rounded())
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
        self.samplesDecoded = 0
        self.nextFrameDataSize = 0
    }

    /**
     Decodes one frame of audio and advances the internal time by
     1152 / samplerate seconds. Returns nil if there is not enough data.
     */
    func decode() -> Samples? {
        // Do we have at least enough information to decode the frame header?
        if self.nextFrameDataSize == 0 {
            if !self.buffer.has(48) {
                return nil
            }
            self.nextFrameDataSize = self.decodeHeader()
        }

        if self.nextFrameDataSize == 0 || !self.buffer.has(self.nextFrameDataSize << 3) {
            return nil
        }

        self.decodeFrame()
        self.nextFrameDataSize = 0

        let samples = Samples(
            time: self.currentTime,
            count: Samples.perFrame,
            left: Array(UnsafeBufferPointer(start: self.left, count: Samples.perFrame)),
            right: Array(UnsafeBufferPointer(start: self.right, count: Samples.perFrame))
        )

        self.samplesDecoded += Samples.perFrame
        self.currentTime = Double(self.samplesDecoded) / Double(AudioConsts.sampleRate[self.samplerateIndex])

        return samples
    }

    private func findFrameSync() -> Bool {
        let bytes = self.buffer.bytes
        var i = self.buffer.bitIndex >> 3
        while i < self.buffer.length - 1 {
            if bytes[i] == 0xFF && (bytes[i + 1] & 0xFE) == 0xFC {
                self.buffer.bitIndex = ((i + 1) << 3) + 3
                return true
            }
            i += 1
        }
        self.buffer.bitIndex = min((i + 1) << 3, self.buffer.length << 3)
        return false
    }

    /**
     Decodes a frame header and returns the size of the frame data that
     follows it, or 0 if no valid header was found.
     */
    private func decodeHeader() -> Int {
        if !self.buffer.has(48) {
            return 0
        }

        self.buffer.skipBytes(0x00)
        let sync = self.buffer.read(11)

        // Attempt to resync if no syncword was found. This sucks balls. The MP2
        // stream contains a syncword just before every frame (11 bits set to 1).
        // However, this syncword is not guaranteed to not occur elsewhere in the
        // stream. So, if we have to resync, we also have to check if the header
        // (samplerate, bitrate) differs from the one we had before. This all
        // may still lead to garbage data being decoded :/

        if sync != Int(FrameTypes.sync) && !self.findFrameSync() {
            return 0
        }

        self.version = self.buffer.read(2)
        self.layer = self.buffer.read(2)
        let hasCRC = self.buffer.read(1) == 0

        if self.version != Int(MpegVersion.v1) || self.layer != Int(AudioLayer.layer2) {
            return 0
        }

        let bitrateIndex = self.buffer.read(4) - 1
        if bitrateIndex < 0 || bitrateIndex > 13 {
            return 0 // free format or invalid
        }

        let samplerateIndex = self.buffer.read(2)
        if samplerateIndex == 3 {
            return 0
        }

        let padding = self.buffer.read(1)
        self.buffer.skip(1) // f_private
        let mode = self.buffer.read(2)

        // If we already have a header, make sure the samplerate, bitrate and
        // number of channels are still the same, otherwise we might have
        // missed sync. Switching between the stereo modes is fine, some
        // encoders choose the mode for every frame.
        let isMono = mode == Int(AudioMode.mono)
        let wasMono = self.mode == Int(AudioMode.mono)
        if self.hasFrameHeader && (
            self.bitrateIndex != bitrateIndex ||
            self.samplerateIndex != samplerateIndex ||
            wasMono != isMono
        ) {
            return 0
        }

        self.bitrateIndex = bitrateIndex
        self.samplerateIndex = samplerateIndex
        self.mode = mode
        self.hasFrameHeader = true

        // Parse the mode_extension, set up the stereo bound
        if mode == Int(AudioMode.jointStereo) {
            self.bound = (self.buffer.read(2) + 1) << 2
        } else {
            self.buffer.skip(2)
            self.bound = isMono ? 0 : 32
        }

        // Discard the last 4 bits of the header and the CRC value, if present
        self.buffer.skip(4) // copyright(1), original(1), emphasis(2)
        if hasCRC {
            self.buffer.skip(16)
        }

        // Compute frame size, check if we have enough data to decode the whole
        // frame.
        let bitrate = Int(AudioConsts.bitRate[self.bitrateIndex])
        let samplerate = Int(AudioConsts.sampleRate[self.samplerateIndex])
        let frameSize = (144000 * bitrate / samplerate) + padding
        return frameSize - (hasCRC ? 6 : 4)
    }

    private func decodeFrame() {
        // Prepare the quantizer table lookups
        let tab1 = (self.mode == Int(AudioMode.mono)) ? 0 : 1
        let tab2 = Int(AudioConsts.quantLUTstep1[tab1][self.bitrateIndex])
        var tab3 = Int(AudioConsts.quantLUTstep2[tab2][self.samplerateIndex])
        let sblimit = tab3 & 63
        tab3 >>= 6

        if self.bound > sblimit {
            self.bound = sblimit
        }

        // Read the allocation information
        for sb in 0..<self.bound {
            self.allocation[sb] = self.readAllocation(sb: sb, tab3: tab3)
            self.allocation[32 + sb] = self.readAllocation(sb: sb, tab3: tab3)
        }

        for sb in self.bound..<sblimit {
            let allocation = self.readAllocation(sb: sb, tab3: tab3)
            self.allocation[sb] = allocation
            self.allocation[32 + sb] = allocation
        }

        // Read scale factor selector information
        let channels = (self.mode == Int(AudioMode.mono)) ? 1 : 2
        for sb in 0..<sblimit {
            for ch in 0..<channels where self.allocation[ch * 32 + sb] != nil {
                self.scaleFactorInfo[ch * 32 + sb] = self.buffer.read(2)
            }
            if self.mode == Int(AudioMode.mono) {
                self.scaleFactorInfo[32 + sb] = self.scaleFactorInfo[sb]
            }
        }

        // Read scale factors
        for sb in 0..<sblimit {
            for ch in 0..<channels where self.allocation[ch * 32 + sb] != nil {
                let sf = (ch * 32 + sb) * 3
                switch self.scaleFactorInfo[ch * 32 + sb] {
                case 0:
                    self.scaleFactor[sf + 0] = self.buffer.read(6)
                    self.scaleFactor[sf + 1] = self.buffer.read(6)
                    self.scaleFactor[sf + 2] = self.buffer.read(6)
                case 1:
                    let value = self.buffer.read(6)
                    self.scaleFactor[sf + 0] = value
                    self.scaleFactor[sf + 1] = value
                    self.scaleFactor[sf + 2] = self.buffer.read(6)
                case 2:
                    let value = self.buffer.read(6)
                    self.scaleFactor[sf + 0] = value
                    self.scaleFactor[sf + 1] = value
                    self.scaleFactor[sf + 2] = value
                default:
                    self.scaleFactor[sf + 0] = self.buffer.read(6)
                    let value = self.buffer.read(6)
                    self.scaleFactor[sf + 1] = value
                    self.scaleFactor[sf + 2] = value
                }
            }
            if self.mode == Int(AudioMode.mono) {
                let sf = sb * 3
                self.scaleFactor[96 + sf + 0] = self.scaleFactor[sf + 0]
                self.scaleFactor[96 + sf + 1] = self.scaleFactor[sf + 1]
                self.scaleFactor[96 + sf + 2] = self.scaleFactor[sf + 2]
            }
        }

        // Coefficient input and reconstruction
        let sample = self.sample
        let D = self.D
        let U = self.U
        var outPos = 0
        for part in 0..<3 {
            for _ in 0..<4 { // granule

                // Read the samples
                for sb in 0..<self.bound {
                    self.readSamples(ch: 0, sb: sb, part: part)
                    self.readSamples(ch: 1, sb: sb, part: part)
                }
                for sb in self.bound..<sblimit {
                    self.readSamples(ch: 0, sb: sb, part: part)
                    sample[96 + sb * 3 + 0] = sample[sb * 3 + 0]
                    sample[96 + sb * 3 + 1] = sample[sb * 3 + 1]
                    sample[96 + sb * 3 + 2] = sample[sb * 3 + 2]
                }
                for sb in sblimit..<32 {
                    sample[sb * 3 + 0] = 0
                    sample[sb * 3 + 1] = 0
                    sample[sb * 3 + 2] = 0
                    sample[96 + sb * 3 + 0] = 0
                    sample[96 + sb * 3 + 1] = 0
                    sample[96 + sb * 3 + 2] = 0
                }

                // Synthesis loop
                for p in 0..<3 {
                    // Shifting step
                    self.vPos = (self.vPos - 64) & 1023

                    for ch in 0..<2 {
                        let V = self.V + ch * 1024
                        AudioDecoder.idct36(sample + ch * 96, p, V, self.vPos)

                        // Build U, windowing, calculate output
                        for i in 0..<32 {
                            U[i] = 0
                        }

                        var dIndex = 512 - (self.vPos >> 1)
                        var vIndex = (self.vPos % 128) >> 1
                        while vIndex < 1024 {
                            for i in 0..<32 {
                                U[i] += D[dIndex] * V[vIndex]
                                dIndex += 1
                                vIndex += 1
                            }

                            vIndex += 128 - 32
                            dIndex += 64 - 32
                        }

                        dIndex -= (512 - 32)
                        vIndex = (128 - 32 + 1024) - vIndex
                        while vIndex < 1024 {
                            for i in 0..<32 {
                                U[i] += D[dIndex] * V[vIndex]
                                dIndex += 1
                                vIndex += 1
                            }

                            vIndex += 128 - 32
                            dIndex += 64 - 32
                        }

                        // Output samples
                        let out = ch == 0 ? self.left : self.right
                        for j in 0..<32 {
                            out[outPos + j] = U[j] / -1090519040.0
                        }
                    } // End of synthesis channel loop
                    outPos += 32
                } // End of synthesis sub-block loop

            } // Decoding of the granule finished
        }

        self.buffer.align()
    }

    private func readAllocation(sb: Int, tab3: Int) -> QuantizerSpec? {
        let tab4 = Int(AudioConsts.quantLUTstep3[tab3][sb])
        let qtab = Int(AudioConsts.quantLUTstep4[tab4 & 15][self.buffer.read(tab4 >> 4)])
        return qtab != 0 ? AudioConsts.quantTab[qtab - 1] : nil
    }

    private func readSamples(ch: Int, sb: Int, part: Int) {
        let s = self.sample + (ch * 32 + sb) * 3

        guard let q = self.allocation[ch * 32 + sb] else {
            // No bits allocated for this subband
            s[0] = 0
            s[1] = 0
            s[2] = 0
            return
        }

        // Resolve scalefactor
        var sf = self.scaleFactor[(ch * 32 + sb) * 3 + part]
        if sf == 63 {
            sf = 0
        } else {
            let shift = sf / 3
            sf = (AudioConsts.scalefactorBase[sf % 3] + ((1 << shift) >> 1)) >> shift
        }

        // Decode samples
        var adj = q.levels
        if q.group != 0 {
            // Decode grouped samples
            var val = self.buffer.read(q.bits)
            s[0] = val % adj
            val /= adj
            s[1] = val % adj
            s[2] = val / adj
        } else {
            // Decode direct samples
            s[0] = self.buffer.read(q.bits)
            s[1] = self.buffer.read(q.bits)
            s[2] = self.buffer.read(q.bits)
        }

        // Postmultiply samples
        let scale = 65536 / (adj + 1)
        adj = ((adj + 1) >> 1) - 1

        for i in 0..<3 {
            let val = (adj - s[i]) * scale
            s[i] = (val * (sf >> 12) + ((val * (sf & 4095) + 2048) >> 12)) >> 12
        }
    }

    /**
     Inverse DCT of one sub-block of 32 subband samples into the synthesis
     buffer `d` at position `dp`. `s` holds the samples of one channel as
     [subband][part].
     */
    private static func idct36(_ s: UnsafeMutablePointer<Int>, _ ss: Int, _ d: UnsafeMutablePointer<Float>, _ dp: Int) {
        var t01, t02, t03, t04, t05, t06, t07, t08, t09, t10, t11, t12: Float
        var t13, t14, t15, t16, t17, t18, t19, t20, t21, t22, t23, t24: Float
        var t25, t26, t27, t28, t29, t30, t31, t32, t33: Float

        t01 = Float(s[0 * 3 + ss] + s[31 * 3 + ss]); t02 = Float(s[0 * 3 + ss] - s[31 * 3 + ss]) * 0.500602998235
        t03 = Float(s[1 * 3 + ss] + s[30 * 3 + ss]); t04 = Float(s[1 * 3 + ss] - s[30 * 3 + ss]) * 0.505470959898
        t05 = Float(s[2 * 3 + ss] + s[29 * 3 + ss]); t06 = Float(s[2 * 3 + ss] - s[29 * 3 + ss]) * 0.515447309923
        t07 = Float(s[3 * 3 + ss] + s[28 * 3 + ss]); t08 = Float(s[3 * 3 + ss] - s[28 * 3 + ss]) * 0.53104259109
        t09 = Float(s[4 * 3 + ss] + s[27 * 3 + ss]); t10 = Float(s[4 * 3 + ss] - s[27 * 3 + ss]) * 0.553103896034
        t11 = Float(s[5 * 3 + ss] + s[26 * 3 + ss]); t12 = Float(s[5 * 3 + ss] - s[26 * 3 + ss]) * 0.582934968206
        t13 = Float(s[6 * 3 + ss] + s[25 * 3 + ss]); t14 = Float(s[6 * 3 + ss] - s[25 * 3 + ss]) * 0.622504123036
        t15 = Float(s[7 * 3 + ss] + s[24 * 3 + ss]); t16 = Float(s[7 * 3 + ss] - s[24 * 3 + ss]) * 0.674808341455
        t17 = Float(s[8 * 3 + ss] + s[23 * 3 + ss]); t18 = Float(s[8 * 3 + ss] - s[23 * 3 + ss]) * 0.744536271002
        t19 = Float(s[9 * 3 + ss] + s[22 * 3 + ss]); t20 = Float(s[9 * 3 + ss] - s[22 * 3 + ss]) * 0.839349645416
        t21 = Float(s[10 * 3 + ss] + s[21 * 3 + ss]); t22 = Float(s[10 * 3 + ss] - s[21 * 3 + ss]) * 0.972568237862
        t23 = Float(s[11 * 3 + ss] + s[20 * 3 + ss]); t24 = Float(s[11 * 3 + ss] - s[20 * 3 + ss]) * 1.16943993343
        t25 = Float(s[12 * 3 + ss] + s[19 * 3 + ss]); t26 = Float(s[12 * 3 + ss] - s[19 * 3 + ss]) * 1.48416461631
        t27 = Float(s[13 * 3 + ss] + s[18 * 3 + ss]); t28 = Float(s[13 * 3 + ss] - s[18 * 3 + ss]) * 2.05778100995
        t29 = Float(s[14 * 3 + ss] + s[17 * 3 + ss]); t30 = Float(s[14 * 3 + ss] - s[17 * 3 + ss]) * 3.40760841847
        t31 = Float(s[15 * 3 + ss] + s[16 * 3 + ss]); t32 = Float(s[15 * 3 + ss] - s[16 * 3 + ss]) * 10.1900081235

        t33 = t01 + t31; t31 = (t01 - t31) * 0.502419286188
        t01 = t03 + t29; t29 = (t03 - t29) * 0.52249861494
        t03 = t05 + t27; t27 = (t05 - t27) * 0.566944034816
        t05 = t07 + t25; t25 = (t07 - t25) * 0.64682178336
        t07 = t09 + t23; t23 = (t09 - t23) * 0.788154623451
        t09 = t11 + t21; t21 = (t11 - t21) * 1.06067768599
        t11 = t13 + t19; t19 = (t13 - t19) * 1.72244709824
        t13 = t15 + t17; t17 = (t15 - t17) * 5.10114861869
        t15 = t33 + t13; t13 = (t33 - t13) * 0.509795579104
        t33 = t01 + t11; t01 = (t01 - t11) * 0.601344886935
        t11 = t03 + t09; t09 = (t03 - t09) * 0.899976223136
        t03 = t05 + t07; t07 = (t05 - t07) * 2.56291544774
        t05 = t15 + t03; t15 = (t15 - t03) * 0.541196100146
        t03 = t33 + t11; t11 = (t33 - t11) * 1.30656296488
        t33 = t05 + t03; t05 = (t05 - t03) * 0.707106781187
        t03 = t15 + t11; t15 = (t15 - t11) * 0.707106781187
        t03 += t15
        t11 = t13 + t07; t13 = (t13 - t07) * 0.541196100146
        t07 = t01 + t09; t09 = (t01 - t09) * 1.30656296488
        t01 = t11 + t07; t07 = (t11 - t07) * 0.707106781187
        t11 = t13 + t09; t13 = (t13 - t09) * 0.707106781187
        t11 += t13; t01 += t11
        t11 += t07; t07 += t13
        t09 = t31 + t17; t31 = (t31 - t17) * 0.509795579104
        t17 = t29 + t19; t29 = (t29 - t19) * 0.601344886935
        t19 = t27 + t21; t21 = (t27 - t21) * 0.899976223136
        t27 = t25 + t23; t23 = (t25 - t23) * 2.56291544774
        t25 = t09 + t27; t09 = (t09 - t27) * 0.541196100146
        t27 = t17 + t19; t19 = (t17 - t19) * 1.30656296488
        t17 = t25 + t27; t27 = (t25 - t27) * 0.707106781187
        t25 = t09 + t19; t19 = (t09 - t19) * 0.707106781187
        t25 += t19
        t09 = t31 + t23; t31 = (t31 - t23) * 0.541196100146
        t23 = t29 + t21; t21 = (t29 - t21) * 1.30656296488
        t29 = t09 + t23; t23 = (t09 - t23) * 0.707106781187
        t09 = t31 + t21; t31 = (t31 - t21) * 0.707106781187
        t09 += t31; t29 += t09; t09 += t23; t23 += t31
        t17 += t29; t29 += t25; t25 += t09; t09 += t27
        t27 += t23; t23 += t19; t19 += t31
        t21 = t02 + t32; t02 = (t02 - t32) * 0.502419286188
        t32 = t04 + t30; t04 = (t04 - t30) * 0.52249861494
        t30 = t06 + t28; t28 = (t06 - t28) * 0.566944034816
        t06 = t08 + t26; t08 = (t08 - t26) * 0.64682178336
        t26 = t10 + t24; t10 = (t10 - t24) * 0.788154623451
        t24 = t12 + t22; t22 = (t12 - t22) * 1.06067768599
        t12 = t14 + t20; t20 = (t14 - t20) * 1.72244709824
        t14 = t16 + t18; t16 = (t16 - t18) * 5.10114861869
        t18 = t21 + t14; t14 = (t21 - t14) * 0.509795579104
        t21 = t32 + t12; t32 = (t32 - t12) * 0.601344886935
        t12 = t30 + t24; t24 = (t30 - t24) * 0.899976223136
        t30 = t06 + t26; t26 = (t06 - t26) * 2.56291544774
        t06 = t18 + t30; t18 = (t18 - t30) * 0.541196100146
        t30 = t21 + t12; t12 = (t21 - t12) * 1.30656296488
        t21 = t06 + t30; t30 = (t06 - t30) * 0.707106781187
        t06 = t18 + t12; t12 = (t18 - t12) * 0.707106781187
        t06 += t12
        t18 = t14 + t26; t26 = (t14 - t26) * 0.541196100146
        t14 = t32 + t24; t24 = (t32 - t24) * 1.30656296488
        t32 = t18 + t14; t14 = (t18 - t14) * 0.707106781187
        t18 = t26 + t24; t24 = (t26 - t24) * 0.707106781187
        t18 += t24; t32 += t18
        t18 += t14; t26 = t14 + t24
        t14 = t02 + t16; t02 = (t02 - t16) * 0.509795579104
        t16 = t04 + t20; t04 = (t04 - t20) * 0.601344886935
        t20 = t28 + t22; t22 = (t28 - t22) * 0.899976223136
        t28 = t08 + t10; t10 = (t08 - t10) * 2.56291544774
        t08 = t14 + t28; t14 = (t14 - t28) * 0.541196100146
        t28 = t16 + t20; t20 = (t16 - t20) * 1.30656296488
        t16 = t08 + t28; t28 = (t08 - t28) * 0.707106781187
        t08 = t14 + t20; t20 = (t14 - t20) * 0.707106781187
        t08 += t20
        t14 = t02 + t10; t02 = (t02 - t10) * 0.541196100146
        t10 = t04 + t22; t22 = (t04 - t22) * 1.30656296488
        t04 = t14 + t10; t10 = (t14 - t10) * 0.707106781187
        t14 = t02 + t22; t02 = (t02 - t22) * 0.707106781187
        t14 += t02; t04 += t14; t14 += t10; t10 += t02
        t16 += t04; t04 += t08; t08 += t14; t14 += t28
        t28 += t10; t10 += t20; t20 += t02; t21 += t16
        t16 += t32; t32 += t04; t04 += t06; t06 += t08
        t08 += t18; t18 += t14; t14 += t30; t30 += t28
        t28 += t26; t26 += t10; t10 += t12; t12 += t20
        t20 += t24; t24 += t02

        d[dp + 48] = -t33
        d[dp + 49] = -t21; d[dp + 47] = -t21
        d[dp + 50] = -t17; d[dp + 46] = -t17
        d[dp + 51] = -t16; d[dp + 45] = -t16
        d[dp + 52] = -t01; d[dp + 44] = -t01
        d[dp + 53] = -t32; d[dp + 43] = -t32
        d[dp + 54] = -t29; d[dp + 42] = -t29
        d[dp + 55] = -t04; d[dp + 41] = -t04
        d[dp + 56] = -t03; d[dp + 40] = -t03
        d[dp + 57] = -t06; d[dp + 39] = -t06
        d[dp + 58] = -t25; d[dp + 38] = -t25
        d[dp + 59] = -t08; d[dp + 37] = -t08
        d[dp + 60] = -t11; d[dp + 36] = -t11
        d[dp + 61] = -t18; d[dp + 35] = -t18
        d[dp + 62] = -t09; d[dp + 34] = -t09
        d[dp + 63] = -t14; d[dp + 33] = -t14
        d[dp + 32] = -t05
        d[dp + 0] = t05; d[dp + 31] = -t30
        d[dp + 1] = t30; d[dp + 30] = -t27
        d[dp + 2] = t27; d[dp + 29] = -t28
        d[dp + 3] = t28; d[dp + 28] = -t07
        d[dp + 4] = t07; d[dp + 27] = -t26
        d[dp + 5] = t26; d[dp + 26] = -t23
        d[dp + 6] = t23; d[dp + 25] = -t10
        d[dp + 7] = t10; d[dp + 24] = -t15
        d[dp + 8] = t15; d[dp + 23] = -t12
        d[dp + 9] = t12; d[dp + 22] = -t19
        d[dp + 10] = t19; d[dp + 21] = -t20
        d[dp + 11] = t20; d[dp + 20] = -t13
        d[dp + 12] = t13; d[dp + 19] = -t24
        d[dp + 13] = t24; d[dp + 18] = -t31
        d[dp + 14] = t31; d[dp + 17] = -t02
        d[dp + 15] = t02; d[dp + 16] = 0.0
    }

}

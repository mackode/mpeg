//
//  AudioOutput.swift
//  mpeg
//
//  Created by Mackode - Bartlomiej Makowski on 26/11/2026.
//  Copyright © 2026 pl.mackode. All rights reserved.
//

import AVFoundation

/**
 Plays decoded audio samples in the order they are enqueued.

 All methods have to be called on the queue passed to the initializer.
 */
final class AudioOutput {
    let sampleRate: Int

    /**
     Whether playback was started and not paused.
     */
    private(set) var isPlaying = false

    /**
     Called on the queue when the engine had to be restarted. The samples
     enqueued before may have been lost.
     */
    var onReset: (() -> Void)?

    private let queue: DispatchQueue
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format: AVAudioFormat
    private var configurationObserver: NSObjectProtocol?

    /**
     Time in seconds until samples passed to the hardware can be heard.
     */
    static var outputLatency: Double {
        let session = AVAudioSession.sharedInstance()
        return session.outputLatency + session.ioBufferDuration
    }

    init?(sampleRate: Int, queue: DispatchQueue) {
        guard sampleRate > 0,
            let format = AVAudioFormat(standardFormatWithSampleRate: Double(sampleRate), channels: 2) else {
            return nil
        }

        self.sampleRate = sampleRate
        self.queue = queue
        self.format = format

        // The mixer converts to the sample rate of the hardware
        self.engine.attach(self.node)
        self.engine.connect(self.node, to: self.engine.mainMixerNode, format: format)
        self.engine.prepare()

        // The engine stops when the audio route or the hardware format changes
        self.configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: self.engine,
            queue: nil
        ) { [weak self] _ in
            guard let self = self else {
                return
            }
            self.queue.async {
                self.restartEngine()
            }
        }
    }

    deinit {
        if let observer = self.configurationObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        self.node.stop()
        self.engine.stop()
    }

    /**
     Starts or resumes playing the enqueued samples.
     */
    func play() {
        self.isPlaying = true

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true)
        } catch {
            print("AudioOutput: can not activate the audio session: \(error)")
        }

        self.startEngine()
    }

    /**
     Pauses playback, the enqueued samples are kept.
     */
    func pause() {
        self.isPlaying = false
        self.node.pause()
        self.engine.pause()
    }

    /**
     Drops all enqueued samples.
     */
    func flush() {
        self.node.stop()
        // Playing a node of an engine that is not running raises an exception
        if self.isPlaying && self.engine.isRunning {
            self.node.play()
        }
    }

    func enqueue(_ samples: Samples) {
        let count = samples.count
        guard let buffer = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: AVAudioFrameCount(count)),
            let channels = buffer.floatChannelData else {
            return
        }

        buffer.frameLength = AVAudioFrameCount(count)
        samples.left.withUnsafeBufferPointer { source in
            if let base = source.baseAddress {
                memcpy(channels[0], base, count * MemoryLayout<Float>.size)
            }
        }
        samples.right.withUnsafeBufferPointer { source in
            if let base = source.baseAddress {
                memcpy(channels[1], base, count * MemoryLayout<Float>.size)
            }
        }

        self.node.scheduleBuffer(buffer, completionHandler: nil)
    }

    private func restartEngine() {
        // The engine stopped and its output may have a new format now
        self.engine.connect(self.engine.mainMixerNode, to: self.engine.outputNode, format: nil)
        if self.isPlaying {
            self.startEngine()
        }
        self.onReset?()
    }

    private func startEngine() {
        do {
            if !self.engine.isRunning {
                try self.engine.start()
            }
            self.node.play()
        } catch {
            print("AudioOutput: can not start the audio engine: \(error)")
        }
    }

}

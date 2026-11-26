//
//  PlayerModel.swift
//  mpeg
//
//  Created by Mackode - Bartlomiej Makowski on 26/11/2026.
//  Copyright © 2026 pl.mackode. All rights reserved.
//

import AVFoundation
import Combine
import QuartzCore
import UIKit

/**
 Plays an MPEG-PS file: decodes it on a background queue in step with the
 display refresh, shows the frames in a `VideoView` and plays the audio.

 Video frames are decoded as time passes, audio samples are decoded ahead and
 queued for playback. Whenever the audio starts from an empty queue - at the
 start, after seeking or looping - the clock is held until the first samples
 can be heard, so picture and sound match.

 The published properties and all methods are meant to be used on the main
 thread. The `Player` and the audio output live on the decode queue.
 */
final class PlayerModel: ObservableObject {
    @Published private(set) var title: String
    @Published private(set) var details: String = ""
    @Published private(set) var errorMessage: String? = nil
    @Published private(set) var duration: Double = 0
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var aspectRatio: Double = 16.0 / 9.0
    /**
     Whether the video should play - it only runs when the app is active and
     the user is not dragging the position.
     */
    @Published private(set) var isPlaying: Bool = true
    @Published var loop: Bool = true {
        didSet {
            let loop = self.loop
            self.decodeQueue.async {
                self.player?.loop = loop
            }
        }
    }

    /**
     The view showing the video frames.
     */
    weak var videoView: VideoView? {
        didSet {
            self.videoView?.display(self.lastImage)
        }
    }

    // MARK: Main thread state

    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval?
    // The clock only runs once the audio has started and not while seeking
    private var isClockRunning = false
    // Elapsed time not yet passed to the decoder
    private var pendingTime: Double = 0
    // Time the clock still waits until the queued audio can be heard
    private var clockDelay: Double = 0
    // Exact time of the video, currentTime is only updated in steps
    private var playbackTime: Double = 0
    private var playbackGeneration = 0
    private var isDecoding = false
    private var isLoaded = false
    private var isRunning = false
    private var isActive = false
    private var isScrubbing = false
    private var isSeeking = false
    private var seekTarget: Double? = nil
    // Queued audio samples may have been lost, seek to restore them
    private var needsResync = false
    private var lastImage: CGImage?
    private var interruptionObserver: NSObjectProtocol?

    // MARK: Decode queue state

    private let decodeQueue = DispatchQueue(label: "pl.mackode.mpeg.decode", qos: .userInteractive)
    private var player: Player?
    private var audioOutput: AudioOutput?
    // Whether the audio output starts from an empty queue when it plays next
    private var audioNeedsClockHold = true
    private let imageConverter = FrameImageConverter()
    private var decodedFrame: Frame?

    /**
     Loads the video at `url`. Playback starts as soon as the scene is active.
     */
    init(url: URL?) {
        guard let url = url else {
            self.title = "No video"
            self.errorMessage = "The video file is missing.\nSee README.md for how to add it."
            self.isPlaying = false
            return
        }

        self.title = url.deletingPathExtension().lastPathComponent

        // Calls and other audio interruptions stop the audio
        self.interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            self?.handleInterruption(notification)
        }

        let loop = self.loop
        self.decodeQueue.async {
            self.load(url: url, loop: loop)
        }
    }

    deinit {
        if let observer = self.interruptionObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        self.displayLink?.invalidate()
    }

    // MARK: Playback control

    func play() {
        if self.needsResync {
            self.needsResync = false
            self.seek(to: self.playbackTime)
        }

        self.isPlaying = true
        self.updatePlayback()
    }

    func pause() {
        self.isPlaying = false
        self.updatePlayback()
    }

    func togglePlayback() {
        if self.isPlaying {
            self.pause()
        } else {
            self.play()
        }
    }

    /**
     Resumes playback when the app becomes active.
     */
    func activate() {
        self.isActive = true
        self.updatePlayback()
    }

    /**
     Pauses playback while the app is inactive.
     */
    func deactivate() {
        self.isActive = false
        self.updatePlayback()
    }

    /**
     Jumps to the given time in seconds.
     */
    func seek(to time: Double) {
        guard self.isLoaded else {
            return
        }

        self.currentTime = time
        self.playbackTime = time
        self.seekTarget = time
        self.performSeek()
    }

    /**
     Pauses playback while the user drags the position.
     */
    func beginScrubbing() {
        self.isScrubbing = true
        self.updatePlayback()
    }

    func endScrubbing(at time: Double) {
        self.seek(to: time)
        self.isScrubbing = false
        self.updatePlayback()
    }

    // MARK: Playback

    private func updatePlayback() {
        let shouldRun = self.isLoaded && self.isActive && self.isPlaying && !self.isScrubbing
        if shouldRun == self.isRunning {
            return
        }

        self.isRunning = shouldRun
        if shouldRun {
            self.startPlayback()
        } else {
            self.stopPlayback()
        }
    }

    private func startPlayback() {
        // Stop the clock until the audio has started
        self.playbackGeneration += 1
        let generation = self.playbackGeneration
        self.isClockRunning = false

        self.decodeQueue.async {
            let clockHold = self.startAudio()

            DispatchQueue.main.async {
                guard generation == self.playbackGeneration && self.isRunning else {
                    return
                }
                self.clockDelay = clockHold
                self.pendingTime = 0
                self.lastTimestamp = nil
                self.isClockRunning = true
            }
        }

        if self.displayLink == nil {
            let displayLink = CADisplayLink(target: DisplayLinkTarget(model: self), selector: #selector(DisplayLinkTarget.step(_:)))
            displayLink.add(to: .main, forMode: .common)
            self.displayLink = displayLink
        }
        self.displayLink?.isPaused = false
    }

    private func stopPlayback() {
        self.isClockRunning = false
        self.displayLink?.isPaused = true
        self.decodeQueue.async {
            self.audioOutput?.pause()
        }
    }

    /**
     Called by the display link before every screen refresh.
     */
    fileprivate func step(_ displayLink: CADisplayLink) {
        guard self.isClockRunning && !self.isSeeking else {
            self.lastTimestamp = nil
            return
        }

        let now = displayLink.timestamp
        var elapsed = self.lastTimestamp.map { now - $0 } ?? 0
        self.lastTimestamp = now

        if self.clockDelay > 0 {
            let delay = min(self.clockDelay, elapsed)
            self.clockDelay -= delay
            elapsed -= delay
        }

        // Don't try to catch up after an interruption
        self.pendingTime = min(self.pendingTime + elapsed, 0.25)

        if self.isDecoding {
            return
        }

        let tick = self.pendingTime
        self.pendingTime = 0
        self.isDecoding = true

        self.decodeQueue.async {
            self.decode(tick: tick)
        }
    }

    private func performSeek() {
        guard !self.isSeeking, let time = self.seekTarget else {
            return
        }

        self.seekTarget = nil
        self.isSeeking = true

        self.decodeQueue.async {
            let (image, clockHold) = self.decodeSeek(to: time)

            DispatchQueue.main.async {
                self.isSeeking = false
                self.show(image)
                self.clockDelay = clockHold
                self.pendingTime = 0
                self.lastTimestamp = nil

                // Seek again if the position changed in the meantime
                self.performSeek()
            }
        }
    }

    private func handleInterruption(_ notification: Notification) {
        guard let value = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
            let type = AVAudioSession.InterruptionType(rawValue: value) else {
            return
        }

        if type == .began {
            // The system stopped the audio, queued samples may be lost
            self.needsResync = true
            self.pause()
        } else if type == .ended {
            let options = (notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt)
                .map { AVAudioSession.InterruptionOptions(rawValue: $0) } ?? []
            if options.contains(.shouldResume) {
                self.play()
            }
        }
    }

    /**
     Restores the queued audio after it was lost.
     */
    private func resync() {
        if self.isRunning {
            self.seek(to: self.playbackTime)
        } else {
            self.needsResync = true
        }
    }

    // MARK: Decoding (on the decode queue)

    private func load(url: URL, loop: Bool) {
        guard let player = Player(url: url), player.hasHeaders else {
            DispatchQueue.main.async {
                self.errorMessage = "\(url.lastPathComponent) is not a supported MPEG-1 file."
                self.isPlaying = false
            }
            return
        }

        player.loop = loop
        player.onVideoFrame = { [weak self] _, frame in
            self?.decodedFrame = frame
        }
        player.onAudioSamples = { [weak self] _, samples in
            self?.audioOutput?.enqueue(samples)
        }

        if player.numAudioStreams > 0, let audioOutput = AudioOutput(sampleRate: player.samplerate, queue: self.decodeQueue) {
            audioOutput.onReset = { [weak self] in
                DispatchQueue.main.async {
                    self?.resync()
                }
            }
            self.audioOutput = audioOutput
        } else {
            player.isAudioEnabled = false
        }

        // Show the first frame until playback starts
        let image = player.decodeVideo().flatMap { self.imageConverter.image(from: $0) }
        player.rewind()

        self.player = player

        let duration = player.duration ?? 0
        let aspectRatio = player.displayAspectRatio
        let details = PlayerModel.details(of: player)

        DispatchQueue.main.async {
            self.duration = duration
            if aspectRatio > 0 {
                self.aspectRatio = aspectRatio
            }
            self.details = details
            self.show(image)
            self.isLoaded = true
            self.updatePlayback()
        }
    }

    /**
     Starts playing the audio and returns how long the clock has to wait
     until the first samples can be heard.
     */
    private func startAudio() -> Double {
        guard let player = self.player else {
            return 0
        }

        if player.hasEnded {
            player.rewind()
            self.flushAudio()
        }

        guard let audioOutput = self.audioOutput else {
            return 0
        }

        audioOutput.play()
        let latency = AudioOutput.outputLatency
        player.audioLeadTime = latency + 0.2

        // Queue the first samples right away
        player.decode(tick: 0)
        return self.takeClockHold(latency: latency)
    }

    private func decode(tick: Double) {
        guard let player = self.player else {
            DispatchQueue.main.async {
                self.isDecoding = false
            }
            return
        }

        let previousTime = player.time
        player.decode(tick: tick)

        // Only the last of the frames decoded is shown
        let image = self.takeDecodedImage()
        let time = player.time
        let hasEnded = player.hasEnded

        // After looping, the audio continues from an empty queue
        var clockHold = 0.0
        if time < previousTime && !hasEnded && self.audioOutput != nil {
            clockHold = AudioOutput.outputLatency
        }

        DispatchQueue.main.async {
            self.isDecoding = false
            self.clockDelay = max(self.clockDelay, clockHold)
            self.show(image)
            self.updateTime(time)

            if hasEnded {
                self.pause()
            }
        }
    }

    private func decodeSeek(to time: Double) -> (CGImage?, Double) {
        guard let player = self.player else {
            return (nil, 0)
        }

        self.flushAudio()
        self.decodedFrame = nil
        player.seek(to: time, exact: true)
        let image = self.takeDecodedImage()

        // If the audio is playing, the samples queued by seeking play right
        // away, otherwise the clock is held when playback starts
        var clockHold = 0.0
        if let audioOutput = self.audioOutput, audioOutput.isPlaying {
            clockHold = self.takeClockHold(latency: AudioOutput.outputLatency)
        }
        return (image, clockHold)
    }

    private func flushAudio() {
        self.audioOutput?.flush()
        self.audioNeedsClockHold = true
    }

    private func takeClockHold(latency: Double) -> Double {
        let clockHold = self.audioNeedsClockHold ? latency : 0
        self.audioNeedsClockHold = false
        return clockHold
    }

    private func takeDecodedImage() -> CGImage? {
        guard let frame = self.decodedFrame else {
            return nil
        }

        self.decodedFrame = nil
        return self.imageConverter.image(from: frame)
    }

    // MARK: Presentation (on the main thread)

    private func show(_ image: CGImage?) {
        guard let image = image else {
            return
        }

        self.lastImage = image
        self.videoView?.display(image)
    }

    private func updateTime(_ time: Double) {
        if self.isScrubbing || self.isSeeking || self.seekTarget != nil {
            return
        }

        self.playbackTime = time

        // Avoid updating the UI for every frame
        if abs(time - self.currentTime) >= 0.1 || time < self.currentTime {
            self.currentTime = time
        }
    }

    private static func details(of player: Player) -> String {
        var details = [String]()
        if player.numVideoStreams > 0 {
            details.append("\(player.width)×\(player.height)")
            details.append(String(format: "%.2f fps", player.framerate))
        }
        if player.numAudioStreams > 0 && player.samplerate > 0 {
            details.append(String(format: "%.1f kHz", Double(player.samplerate) / 1000))
        }
        return details.joined(separator: " · ")
    }

}

/**
 Forwards display link callbacks without retaining the model - a display link
 retains its target.
 */
private final class DisplayLinkTarget: NSObject {
    weak var model: PlayerModel?

    init(model: PlayerModel) {
        self.model = model
    }

    @objc func step(_ displayLink: CADisplayLink) {
        self.model?.step(displayLink)
    }
}

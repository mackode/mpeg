//
//  ContentView.swift
//  mpeg
//
//  Created by Mackode - Bartlomiej Makowski on 06/09/2019.
//  Copyright © 2019 pl.mackode. All rights reserved.
//

import SwiftUI

struct ContentView: View {
    @ObservedObject var model: PlayerModel

    // Position while the user drags the slider
    @State private var scrubTime: Double = 0
    @State private var isScrubbing = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black

                VideoSurface(model: self.model)
                    .aspectRatio(CGFloat(self.model.aspectRatio), contentMode: .fit)

                if self.model.errorMessage != nil {
                    Text(self.model.errorMessage ?? "")
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                        .padding()
                }
            }

            VStack(spacing: 12) {
                Slider(
                    value: self.position,
                    in: 0...max(self.model.duration, 0.1),
                    onEditingChanged: self.scrubbingChanged
                )
                .disabled(self.model.duration <= 0)

                HStack {
                    Text(ContentView.format(self.isScrubbing ? self.scrubTime : self.model.currentTime))
                    Spacer()
                    Text(ContentView.format(self.model.duration))
                }
                .font(Font.caption.monospacedDigit())
                .foregroundColor(.secondary)

                HStack(spacing: 24) {
                    Button(action: { self.model.togglePlayback() }) {
                        Image(systemName: self.model.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title)
                            .frame(width: 44, height: 44)
                    }
                    .disabled(self.model.errorMessage != nil)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(self.model.title)
                            .font(.headline)
                            .lineLimit(1)
                        Text(self.model.details)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    Toggle(isOn: self.$model.loop) {
                        Text("Loop")
                    }
                    .fixedSize()
                }
            }
            .padding()
        }
    }

    private var position: Binding<Double> {
        return Binding(
            get: {
                self.isScrubbing ? self.scrubTime : self.model.currentTime
            },
            set: { time in
                self.scrubTime = time
                if self.isScrubbing {
                    self.model.seek(to: time)
                }
            }
        )
    }

    private func scrubbingChanged(_ isEditing: Bool) {
        if isEditing {
            self.scrubTime = self.model.currentTime
            self.isScrubbing = true
            self.model.beginScrubbing()
        } else {
            self.isScrubbing = false
            self.model.endScrubbing(at: self.scrubTime)
        }
    }

    static func format(_ time: Double) -> String {
        let seconds = Int(max(time, 0))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView(model: PlayerModel(url: nil))
    }
}

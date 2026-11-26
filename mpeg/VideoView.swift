//
//  VideoView.swift
//  mpeg
//
//  Created by Mackode - Bartlomiej Makowski on 26/11/2026.
//  Copyright © 2026 pl.mackode. All rights reserved.
//

import SwiftUI
import UIKit

/**
 Shows the frames of a video, stretched to its bounds.
 */
final class VideoView: UIView {

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        self.setUp()
    }

    private func setUp() {
        self.backgroundColor = .black
        // The SwiftUI layout keeps the aspect ratio of the video
        self.layer.contentsGravity = .resize
        self.layer.magnificationFilter = .linear
        self.layer.minificationFilter = .linear
    }

    func display(_ image: CGImage?) {
        self.layer.contents = image
    }

}

/**
 SwiftUI wrapper of the `VideoView` showing the frames of a `PlayerModel`.
 */
struct VideoSurface: UIViewRepresentable {
    let model: PlayerModel

    func makeUIView(context: Context) -> VideoView {
        let view = VideoView(frame: .zero)
        self.model.videoView = view
        return view
    }

    func updateUIView(_ view: VideoView, context: Context) {
        if self.model.videoView !== view {
            self.model.videoView = view
        }
    }
}

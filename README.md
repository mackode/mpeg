# mpeg

MPEG-1 video decoder, MP2 audio decoder and MPEG-PS demuxer written in Swift,
with an iOS demo app that plays a video.

The decoder is a port of [PL_MPEG](https://github.com/phoboslab/pl_mpeg) by
Dominic Szablewski. It has no dependencies besides Foundation and produces the
same frames and samples as the C library.


## Demo app

The app plays `mpeg/bjork-all-is-full-of-love.mpg`. The video is not part of
the repository, download it before building:

```
curl -o mpeg/bjork-all-is-full-of-love.mpg https://phoboslab.org/files/bjork-all-is-full-of-love.mpg
```

Then open `mpeg.xcodeproj` and run the `mpeg` scheme. The app shows the
video with play/pause, a position slider and a loop switch. Playback pauses
while the app is inactive.

The decoder runs on the CPU. Debug builds are a lot slower than release builds
(roughly 50 instead of 350 frames per second for 960x540 video on an older
desktop CPU), so use the Release configuration when measuring performance.


## Using the decoder

`Player` combines the demuxer and the decoders. Hand it the time elapsed since
the last call and it decodes everything up to that time:

```swift
guard let player = Player(url: url) else { return }    // streams from disk
player.audioLeadTime = 0.2                            // decode audio ahead

player.onVideoFrame = { player, frame in
    // frame.y, frame.cb and frame.cr hold the YCrCb planes, or convert it:
    let pixels = frame.pixels(format: .rgba)
}
player.onAudioSamples = { player, samples in
    // samples.left and samples.right, 1152 floats each
}

while !player.hasEnded {
    player.decode(tick: elapsedTime)
}
```

Frames are owned by the decoder and only valid until the next decode call.
`Player` is not thread safe, use it from one thread or serial queue.

Other options:

- `decodeVideo()` and `decodeAudio()` decode a single frame at a time, disable
  the stream you don't need with `isVideoEnabled` / `isAudioEnabled`.
- `seek(to:exact:)` jumps to a time, either to the exact frame or to the
  previous intra frame (faster). `loop` restarts at the end.
- `Player(data:)` plays a file in memory, `Player(buffer:)` any `Buffer`, e.g.
  one you write to while downloading (`Buffer.forAppending()`) or a ring buffer
  filled through its `loadCallback` (`Buffer(capacity:)`).
- `Demuxer`, `VideoDecoder` and `AudioDecoder` can be used on their own, e.g.
  to decode raw MPEG-1 video or MP2 audio.


## Encoding videos

Most `.mpg` files with MPEG-1 video and MP2 audio work, MPEG-2 video is not
supported. To encode a video with ffmpeg:

```
ffmpeg -i input.mp4 -c:v mpeg1video -q:v 0 -c:a mp2 -b:a 192k -f mpeg output.mpg
```


## Tests

Run the tests in Xcode (`Product > Test`). They decode
`mpegTests/Fixtures/test.mpg` and compare the output with values taken from
the PL_MPEG C library. The test video was created with:

```
ffmpeg -f lavfi -i "testsrc2=size=128x72:rate=25" \
  -f lavfi -i "sine=frequency=441:sample_rate=44100" \
  -f lavfi -i "sine=frequency=882:sample_rate=44100" \
  -filter_complex "[1:a][2:a]amerge=inputs=2[a]" -map 0:v -map "[a]" \
  -frames:v 46 -t 1.84 -c:v mpeg1video -b:v 100k -bf 2 -g 12 \
  -c:a mp2 -b:a 96k -ac 2 -fflags +bitexact -f mpeg test.mpg
```


## Differences to PL_MPEG

- The last frame of a video ending with B-frames is returned as well.
- After seeking, B-frames that refer to frames before the intra frame seeked
  to are skipped instead of being returned broken.
- Audio frames switching between stereo and joint stereo are not treated as a
  lost sync.
- Audio packets read while the video decoder looks for its header are kept.
- Corrupt motion vectors and macroblock addresses can not access memory
  outside of the frames.


## Credits

Based on [PL_MPEG](https://github.com/phoboslab/pl_mpeg) by Dominic Szablewski
(MIT license), whose MP2 decoder is based on
[kjmp2](https://keyj.emphy.de/kjmp2/) by Martin J. Fiedler and whose video
decoder is inspired by the Java MPEG-1 decoder by Zoltan Korandi.

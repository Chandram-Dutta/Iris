# Iris

![Space Shooter Demo](Assets/space_shooter.gif)

[Watch the full-quality video](Assets/space_shooter.mov)

A minimal 2D game engine in Swift.

[![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2FChandram-Dutta%2FIris%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/Chandram-Dutta/Iris)

[![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2FChandram-Dutta%2FIris%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/Chandram-Dutta/Iris)

## Philosophy

Iris provides the bare minimum to make games: a window, a game loop, drawing primitives, and input. No scenes, no ECS, no editor. You write code, you draw pixels.

## Public API

```swift
Engine.run(game:)     // Entry point
Game                  // Protocol: update() + draw()
Graphics              // Drawing: clear, fillRect, drawImage, drawText
Color                 // RGBA (Float 0-1)
Image                 // Image.load("path.png")
Font                  // Font.system(size: 16)
Sound                 // Sound.load("shoot.wav")?.play()
Music                 // Music.load("theme.wav")?.play(loop: true), Music.stop()
Input                 // Input.shared.isKeyDown(.space)
Key                   // .left, .right, .up, .down, .w, .a, .s, .d, .space, .escape
DebugInfo             // fps, deltaTime, frameNumber
```

## Hello Game

```swift
import Iris

class MyGame: Game {
    func update(deltaTime: TimeInterval, debug: DebugInfo) {
        // game logic here
    }
    
    func draw(_ g: Graphics, debug: DebugInfo) {
        g.clear(Color(r: 0.1, g: 0.1, b: 0.2))
        g.fillRect(x: 100, y: 100, width: 50, height: 50, color: .red)
        g.drawText("Hello Iris", x: 100, y: 200, font: Font.system(size: 24), color: .white)
    }
}

@MainActor func main() {
    Engine().run(game: MyGame())
}

main()
```

## Coordinate System

- Origin: top-left corner
- X: increases right
- Y: increases down
- Units: pixels

## Error Handling

| Situation | Behavior |
|-----------|----------|
| Missing image file | Returns nil, logs warning |
| Missing audio file | Returns nil, logs warning |
| Drawing outside screen | Allowed (GPU clips) |
| Double-loading assets | Returns cached handle |

## Requirements

- macOS (Metal) or a WebGPU-capable browser (WebAssembly)
- Swift 6.2+

## Running on the Web

Iris games compile to WebAssembly and render with WebGPU. All draw commands,
text, images, keyboard input, pixel-based hitboxes, and audio (sound effects
and music via Web Audio) work in the browser.

One-time setup — install the swift.org toolchain and the WebAssembly Swift SDK
(Xcode's toolchain cannot target wasm):

```sh
brew install swiftly
swiftly init --skip-install
swiftly install 6.3.3 && swiftly use 6.3.3
swift sdk install https://download.swift.org/swift-6.3.3-release/wasm-sdk/swift-6.3.3-RELEASE/swift-6.3.3-RELEASE_wasm.artifactbundle.tar.gz \
  --checksum cabfa08b73bb8ac783927ecd15fa386e99d0c139c5f232445067bcf58379cae7
```

With Xcode 27, Swift 6.3.3 crashes on the macOS 27 SDK (the log shows
`unknown argument: '-target-arch-variant'`). Point it at a macOS 26 SDK, such as
the one some Command Line Tools versions include, before building:

```sh
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk
```

Build the example games and serve the repo root:

```sh
Scripts/build-web.sh          # or: Scripts/build-web.sh release
npx serve .
# open http://localhost:3000/Web/breakout.html (snake.html, spaceshooter.html)
```

Games that load assets during game init (like SpaceShooter) must preload them
first, because browser fetching and decoding are asynchronous:

```swift
#if os(WASI)
    WebRuntime.main {
        await Assets.preload(
            images: ["/path/to/sprite.png"],
            sounds: ["/path/to/shoot.wav"],
            music: ["/path/to/theme.wav"])
        Engine().run(game: MyGame(), config: config)
    }
#else
    Engine().run(game: MyGame(), config: config)
#endif
```

Web notes:

- Browser requirements: Chrome/Edge 113+, or Safari 26+ (WebGPU required).
- The game draws into a `<canvas id="iris-canvas">`; one is created
  automatically if the page doesn't provide it.
- The canvas is fixed at `WindowConfig` size (matching the non-resizable
  window on macOS).
- Asset paths are fetched over HTTP relative to the page, so use root-absolute
  paths (e.g. `/Examples/SpaceShooter/Resources/enemy.png`) and serve the
  directory containing the assets.
- Browsers block audio until the first user interaction (autoplay policy);
  Iris unlocks the audio context automatically on the first keypress or
  click, and music scheduled before that starts playing at that moment.

# Changelog

All notable changes to this project will be documented in this file.

## [1.3.1] - 2026-12-30

### Changed
- The web renderer batches consecutive shapes and uploads each frame's vertices
  in one write, instead of one buffer and draw call per shape.
- CI runs the tests on Linux (#5) and builds the example games for the web.

### Fixed
- Clockwise polygons are now drawn instead of being dropped (#4).
- SpaceShooter pauses once per Escape press instead of toggling every frame the
  key is held (#7).
- The Hello Game documentation snippets compile as written (#6).

## [1.3.0] - 2026-12-30

### Added
- **Web support (WebAssembly + WebGPU)**: Iris games now run in the browser
  with full draw-command parity — shapes, strokes, gradients, blend modes,
  text, and images.
  - New WebGPU renderer (`Sources/Iris/Platform/web/`) mirroring the Metal
    renderer, selected automatically when building for `wasm32-unknown-wasip1`.
  - Text rendering via an OffscreenCanvas-rasterized glyph atlas (monospace,
    matching the macOS Menlo look).
  - Keyboard input mapped from browser `KeyboardEvent.code` to the existing
    `Key` enum; arrow keys/space no longer scroll the page.
  - New public `Assets.preload(images:)` and `WebRuntime.main {}` APIs for
    asynchronous image preloading, so `Image.load` and pixel-based hitbox
    generation (`generateHitbox`) work unchanged on the web.
  - Web audio backend built on the Web Audio API, mirroring the macOS
    backend: overlapping sound effects (same 16-voice cap with voice
    stealing) and a single music channel with pause/resume/volume. The audio
    context unlocks automatically on the first keypress or click (browser
    autoplay policy). `Assets.preload(images:sounds:music:)` decodes audio
    upfront so the synchronous `Sound.load` / `Music.load` APIs work
    unchanged.
  - `Scripts/build-web.sh` builds all three example games with JavaScriptKit's
    PackageToJS plugin into `Web/dist/`, with ready-made HTML pages in `Web/`.
  - All three examples (Breakout, Snake, SpaceShooter) are playable in
    Chrome/Edge 113+ and Safari 26+, with sound.
- **Renderer abstraction**: internal `RendererBackend` protocol decouples the
  engine loop from Metal.

### Fixed
- Gradients now honor their geometry on macOS and the web: linear gradients
  follow their start and end points, and radial gradients render as radial
  instead of linear. Thanks to @bugix for the macOS fix (#1).

## [1.2.0] - 2026-08-12

### Added
- **Audio System**:
  - New `Sound` type for fire-and-forget sound effects with overlapping voices (up to 16 simultaneous) and per-play volume.
  - New `Music` type for a single looping music channel with `play`, `pause`, `resume`, `stop`, and `setVolume` controls.
  - Supports WAV, MP3, and M4A. Assets are cached by path; missing files return `nil` and log a warning.
  - Backed by `AVAudioEngine` on macOS for low-latency playback; silent no-op stubs on other platforms keep cross-platform builds green.
  - SpaceShooter example now plays laser and explosion sound effects plus looping background music that pauses with the game.

## [1.1.3] - 2026-01-02

### Added
- **DocC Documentation**: Added a comprehensive documentation catalog and enabled automatic documentation hosting on the Swift Package Index.
- **Swift-DocC-Plugin**: Integrated the DocC plugin for local documentation generation.

## [1.1.2] - 2026-01-02

### Added
- **MIT License**: Added open-source MIT License to the project.
- **Collision Detection System**:
  - New `Collision` module with support for multiple hitbox shapes (AABB, Circle, Polygon, PixelMask, and Compound).
  - Implementation of the Separating Axis Theorem (SAT) for precise polygon collision detection.
  - Automatic `PixelMask` and convex hull generation from image transparency.
- **Advanced Graphics Features**:
  - Added support for stroke primitives: `strokeCircle`, `strokeRect`, and `strokePolygon`.
  - Added gradient fill support with `fillRectGradient` (Linear and Radial).
  - Improved polygon rendering using a robust ear-clipping triangulation algorithm to handle concave shapes.
- **New Math Module**: Created `Math.swift` with cross-platform matrix operations and SIMD utilities.
- New `Assets` directory organization and better resource management.

### Changed
- Refactored example games (Breakout, Snake, SpaceShooter) to use the new collision and graphics systems.
- Refined and cleaned up public API documentation and code comments.

### Fixed
- **Complete Cross-Platform Support**: Removed all dependencies on Apple-specific `simd` module across the entire codebase.
  - Implemented custom `matrix_float4x4` struct and matrix multiplication for cross-platform compatibility.
  - Added SIMD2 extensions (`.length()`, `.lengthSquared()`) for vector operations.
  - Affected files: `CollisionDetection.swift`, `Hitbox.swift`, `ConvexHull.swift`, `DrawCommand.swift`, `Renderer.swift`, `IrisRunner.swift`.
- **Concurrency Safety**: Made `matrix_float4x4` conform to `Sendable` for Swift 6 strict concurrency checking.
- **Linux/Multi-Platform Build**: Engine now builds successfully on Linux, Windows, and other non-Apple platforms.
- Improved keyboard input responsiveness and fixed input lag issues.
- Fixed resource loading issues in Swift Package Manager environments.

## [0.1.0] - 2025-12-30

### Added
- Initial release of Iris game engine.
- Core engine features.
- Examples: Breakout, Snake, SpaceShooter.


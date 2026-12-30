import Foundation

/// Contains performance and timing information for the current frame.
public struct DebugInfo {
    /// Current frames per second.
    public let fps: Int
    /// Time elapsed since the last frame in seconds.
    public let deltaTime: Double
    /// Total number of frames since the engine started.
    public let frameNumber: UInt64
}

/// The core engine class that manages the game loop and platform integration.
public class Engine {
    /// Whether the engine is currently running the game loop.
    public private(set) var isRunning = false
    /// Current frame debugging information.
    public private(set) var debugInfo = DebugInfo(fps: 0, deltaTime: 0, frameNumber: 0)

    #if os(WASI)
        private var lastInstant: ContinuousClock.Instant?
    #else
        private var lastTime: UInt64 = 0
    #endif
    private let maxDeltaTime: Double = 0.1

    private var debugAccumulator: Double = 0
    private var frameCountForFPS: Int = 0
    private var totalFrameCount: UInt64 = 0
    private var currentFPS: Int = 0

    private var game: Game?
    private let graphics = GraphicsContext()

    var renderer: RendererBackend?

    #if os(macOS)
        private var app: MacApp?
    #endif

    /// Initializes a new Iris engine instance.
    public init() {}

    /// Starts the engine and runs the specified game.
    /// This method is an entry point and will manage the window life cycle.
    /// - Parameters:
    ///   - game: The game instance to run.
    ///   - config: Configuration for the game window.
    @MainActor
    public func run(game: Game, config: WindowConfig = .default) {
        #if os(macOS)
            app = MacApp(engine: self, config: config)
            start(game: game)

            if let metalLayer = app?.window.metalView.metalLayer {
                renderer = Renderer(metalLayer: metalLayer)
            }

            app?.run()
        #elseif os(WASI)
            WebRuntime.installExecutorIfNeeded()
            let app = WebApp(engine: self, config: config)
            app.start(game: game)
        #endif
    }

    func start(game: Game) {
        self.game = game
        isRunning = true
        #if os(WASI)
            lastInstant = ContinuousClock.now
        #else
            lastTime = DispatchTime.now().uptimeNanoseconds
        #endif
    }

    @MainActor
    func tick() {
        guard isRunning, let game = game else { return }

        #if os(WASI)
            let now = ContinuousClock.now
            let elapsed = lastInstant.map { $0.duration(to: now) } ?? .zero
            lastInstant = now
            var deltaTime =
                Double(elapsed.components.seconds)
                + Double(elapsed.components.attoseconds) * 1e-18
        #else
            let currentTime = DispatchTime.now().uptimeNanoseconds
            var deltaTime = Double(currentTime - lastTime) / 1_000_000_000.0
            lastTime = currentTime
        #endif

        deltaTime = min(deltaTime, maxDeltaTime)

        totalFrameCount += 1
        updateDebugInfo(deltaTime: deltaTime)

        game.update(deltaTime: deltaTime, debug: debugInfo)

        graphics.reset()
        game.draw(graphics, debug: debugInfo)

        renderer?.render(commands: graphics.commands)
    }

    /// Stops the game loop and clean up resources.
    public func stop() {
        isRunning = false
        game = nil
        Audio.stopAll()
    }

    private func updateDebugInfo(deltaTime: Double) {
        debugAccumulator += deltaTime
        frameCountForFPS += 1

        if debugAccumulator >= 1.0 {
            let avgDelta = debugAccumulator / Double(frameCountForFPS)
            currentFPS = Int(1.0 / avgDelta)
            debugAccumulator = 0
            frameCountForFPS = 0
        }

        debugInfo = DebugInfo(fps: currentFPS, deltaTime: deltaTime, frameNumber: totalFrameCount)
    }
}

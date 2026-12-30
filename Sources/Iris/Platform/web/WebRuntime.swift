#if os(WASI)
    import JavaScriptEventLoop
    import JavaScriptKit

    /// Web platform runtime support.
    public enum WebRuntime {
        @MainActor private static var installed = false

        /// Installs the JavaScript event loop as Swift's global concurrency
        /// executor. Without this, `await` never resumes in the browser.
        @MainActor
        public static func installExecutorIfNeeded() {
            guard !installed else { return }
            JavaScriptEventLoop.installGlobalExecutor()
            installed = true
        }

        /// Entry point for games that need async setup (such as
        /// ``Assets/preload(images:)``) before starting the engine.
        ///
        /// ```swift
        /// WebRuntime.main {
        ///     await Assets.preload(images: [...])
        ///     Engine().run(game: MyGame(), config: config)
        /// }
        /// ```
        @MainActor
        public static func main(_ body: @escaping @MainActor () async -> Void) {
            installExecutorIfNeeded()
            Task { @MainActor in
                await body()
            }
        }
    }
#endif

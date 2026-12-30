#if os(WASI)
    import JavaScriptKit

    /// Hosts an Iris game in the browser: owns the canvas, drives the game
    /// loop from `requestAnimationFrame`, and keeps the engine alive after
    /// top-level code returns.
    @MainActor
    final class WebApp {
        static var current: WebApp?

        private let engine: Engine
        private let config: WindowConfig
        private var canvas: JSObject?
        private var input: WebInput?
        private var rafClosure: JSClosure?

        init(engine: Engine, config: WindowConfig) {
            self.engine = engine
            self.config = config
        }

        func start(game: Game) {
            WebApp.current = self

            let canvas = makeCanvas()
            self.canvas = canvas
            input = WebInput()

            engine.start(game: game)

            Task { @MainActor in
                guard let renderer = await WebGPURenderer.create(canvas: canvas, config: config)
                else {
                    showFatalError(
                        "This browser does not support WebGPU. "
                            + "Please use a recent version of Chrome, Edge, or Safari.")
                    return
                }
                self.engine.renderer = renderer
                self.beginRenderLoop()
            }
        }

        private func makeCanvas() -> JSObject {
            let document = JSObject.global.document

            var canvas = document.getElementById("iris-canvas")
            if canvas.object == nil {
                canvas = document.createElement("canvas")
                canvas.id = .string("iris-canvas")
                _ = document.body.appendChild(canvas)
            }

            let dpr = JSObject.global.devicePixelRatio.number ?? 1.0
            canvas.width = .number(Double(config.width) * dpr)
            canvas.height = .number(Double(config.height) * dpr)
            _ = canvas.setAttribute(
                "style", "width: \(config.width)px; height: \(config.height)px;")

            JSObject.global.document.title = .string(config.title)

            return canvas.object!
        }

        private func beginRenderLoop() {
            rafClosure = JSClosure { [weak self] _ in
                guard let self else { return .undefined }
                MainActor.assumeIsolated {
                    self.engine.tick()
                    if self.engine.isRunning, let closure = self.rafClosure {
                        _ = JSObject.global.requestAnimationFrame!(closure)
                    }
                }
                return .undefined
            }
            _ = JSObject.global.requestAnimationFrame!(rafClosure!)
        }

        private func showFatalError(_ message: String) {
            let document = JSObject.global.document
            var div = document.createElement("div")
            div.textContent = .string(message)
            _ = div.setAttribute(
                "style",
                "color: #fff; background: #b00020; font: 16px sans-serif; "
                    + "padding: 16px; margin: 16px; border-radius: 8px;")
            _ = document.body.appendChild(div)
            print("[WebApp] \(message)")
        }
    }
#endif

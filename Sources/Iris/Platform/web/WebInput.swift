#if os(WASI)
    import JavaScriptKit

    /// Feeds browser keyboard events into the shared `Input` state, mapping
    /// `KeyboardEvent.code` values to the macOS virtual keycodes used by `Key`.
    @MainActor
    final class WebInput {
        static let codeMap: [String: UInt16] = [
            "ArrowLeft": 123,
            "ArrowRight": 124,
            "ArrowDown": 125,
            "ArrowUp": 126,
            "Space": 49,
            "Escape": 53,
            "KeyW": 13,
            "KeyA": 0,
            "KeyS": 1,
            "KeyD": 2,
        ]

        private var keyDownClosure: JSClosure?
        private var keyUpClosure: JSClosure?
        private var pointerDownClosure: JSClosure?
        private var blurClosure: JSClosure?

        init() {
            keyDownClosure = JSClosure { args in
                // Any keypress counts as the user gesture browsers require
                // before audio may play.
                MainActor.assumeIsolated {
                    WebAudioBackend.shared.unlock()
                }
                guard let event = args.first,
                    let code = event.code.string,
                    let keyCode = WebInput.codeMap[code]
                else { return .undefined }
                _ = event.preventDefault()
                Input.shared.keyDown(keyCode)
                return .undefined
            }
            keyUpClosure = JSClosure { args in
                guard let event = args.first,
                    let code = event.code.string,
                    let keyCode = WebInput.codeMap[code]
                else { return .undefined }
                _ = event.preventDefault()
                Input.shared.keyUp(keyCode)
                return .undefined
            }
            pointerDownClosure = JSClosure { _ in
                MainActor.assumeIsolated {
                    WebAudioBackend.shared.unlock()
                }
                return .undefined
            }
            // Once the page loses focus the browser never delivers the matching
            // keyup, so held keys would otherwise stay down.
            blurClosure = JSClosure { _ in
                Input.shared.releaseAllKeys()
                return .undefined
            }
            _ = JSObject.global.addEventListener!("keydown", keyDownClosure!)
            _ = JSObject.global.addEventListener!("keyup", keyUpClosure!)
            _ = JSObject.global.addEventListener!("pointerdown", pointerDownClosure!)
            _ = JSObject.global.addEventListener!("blur", blurClosure!)
        }
    }
#endif

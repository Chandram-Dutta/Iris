#if os(WASI)
    import JavaScriptKit

    /// Fetches and decodes images in the browser, registering the raw RGBA
    /// pixels with `ImageCache` so the synchronous `Image.load(path)` API (and
    /// pixel-based hitbox generation) works unchanged on the web.
    @MainActor
    enum WebImageLoader {
        static func preload(path: String) async {
            do {
                let responseValue = try await JSPromise(
                    JSObject.global.fetch!(path).object!)!.value()
                guard responseValue.ok.boolean == true else {
                    print("[WebImageLoader] Failed to fetch image: \(path)")
                    return
                }

                let response = responseValue.object!
                let blob = try await JSPromise(response.blob!().object!)!.value()
                let bitmapValue = try await JSPromise(
                    JSObject.global.createImageBitmap!(blob).object!)!.value()
                let bitmap = bitmapValue.object!

                let width = Int(bitmap.width.number ?? 0)
                let height = Int(bitmap.height.number ?? 0)
                guard width > 0, height > 0 else {
                    print("[WebImageLoader] Image has zero size: \(path)")
                    return
                }

                let canvas = JSObject.global.OffscreenCanvas.function!.new(width, height)
                let context = canvas.getContext!("2d", ["willReadFrequently": true].jsValue)
                    .object!
                _ = context.drawImage!(bitmap, 0, 0)

                guard let imageData = context.getImageData!(0, 0, width, height).object,
                    let clampedArray = imageData.data.object,
                    let buffer = clampedArray.buffer.object
                else {
                    print("[WebImageLoader] Failed to read pixels: \(path)")
                    return
                }

                let uint8Array = JSObject.global.Uint8Array.function!.new(buffer)
                let typed = JSTypedArray<UInt8>(unsafelyWrapping: uint8Array)
                let pixels = typed.withUnsafeBytes { Array($0) }

                _ = ImageCache.shared.register(
                    path: path, width: width, height: height, pixels: pixels)
            } catch {
                print("[WebImageLoader] Failed to load image \(path): \(error)")
            }
        }
    }
#endif

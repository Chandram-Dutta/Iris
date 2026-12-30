#if os(WASI)
    import Foundation
    import JavaScriptKit

    /// Web counterpart of `GlyphAtlas`: same shelf-packing atlas and metric
    /// formulas, but glyphs are rasterized with an OffscreenCanvas 2D context
    /// instead of CoreText.
    @MainActor
    final class WebGlyphAtlas {
        private let font: Font
        private let scale: Double

        private var glyphs: [Character: GlyphMetrics] = [:]
        private var atlasPixels: [UInt8] = []
        private var atlasWidth: Int = 1024
        private var atlasHeight: Int = 1024

        private var cursorX: Int = 0
        private var cursorY: Int = 0
        private var rowHeight: Int = 0

        private(set) var isDirty = true
        private(set) var version: UInt32 = 0

        private let canvas: JSObject
        private let context: JSObject

        init(font: Font, scale: Double = 2.0) {
            self.font = font
            self.scale = scale
            self.canvas = JSObject.global.OffscreenCanvas.function!.new(64, 64)
            self.context = canvas.getContext!("2d", ["willReadFrequently": true].jsValue).object!
            atlasPixels = [UInt8](repeating: 0, count: atlasWidth * atlasHeight * 4)
        }

        func ensureGlyphs(for text: String) {
            for char in text {
                if glyphs[char] == nil {
                    rasterizeGlyph(char)
                }
            }
        }

        func getMetrics(for char: Character) -> GlyphMetrics? {
            return glyphs[char]
        }

        func getAtlasData() -> GlyphAtlasData {
            isDirty = false
            return GlyphAtlasData(width: atlasWidth, height: atlasHeight, pixels: atlasPixels)
        }

        private var cssFont: String {
            "\(Double(font.size) * scale)px Menlo, ui-monospace, monospace"
        }

        private func rasterizeGlyph(_ char: Character) {
            let string = String(char)

            var ctx = context.jsValue
            ctx.font = .string(cssFont)
            let measurement = context.measureText!(string)

            let advance = measurement.width.number ?? 0
            let ascent =
                measurement.fontBoundingBoxAscent.number
                ?? ((measurement.actualBoundingBoxAscent.number ?? 0) + 2)
            let descent =
                measurement.fontBoundingBoxDescent.number
                ?? ((measurement.actualBoundingBoxDescent.number ?? 0) + 2)

            let padding = 4
            let glyphWidth = Int(ceil(advance)) + padding * 2
            let glyphHeight = Int(ceil(ascent + descent)) + padding * 2

            if glyphWidth <= padding * 2 || glyphHeight <= padding * 2 || advance <= 0 {
                let metrics = GlyphMetrics(
                    u0: 0, v0: 0, u1: 0, v1: 0,
                    width: 0, height: 0,
                    bearingX: 0, bearingY: 0,
                    advance: Float(advance / scale)
                )
                glyphs[char] = metrics
                return
            }

            if cursorX + glyphWidth > atlasWidth {
                cursorX = 0
                cursorY += rowHeight + 1
                rowHeight = 0
            }

            if cursorY + glyphHeight > atlasHeight {
                growAtlas()
            }

            let glyphPixels = renderGlyphToPixels(
                string: string, width: glyphWidth, height: glyphHeight, padding: padding)

            copyToAtlas(
                pixels: glyphPixels, x: cursorX, y: cursorY, width: glyphWidth, height: glyphHeight)

            let u0 = Float(cursorX) / Float(atlasWidth)
            let u1 = Float(cursorX + glyphWidth) / Float(atlasWidth)
            let v0 = Float(cursorY) / Float(atlasHeight)
            let v1 = Float(cursorY + glyphHeight) / Float(atlasHeight)

            let metrics = GlyphMetrics(
                u0: u0, v0: v0, u1: u1, v1: v1,
                width: Float(Double(glyphWidth) / scale),
                height: Float(Double(glyphHeight) / scale),
                bearingX: Float(Double(-padding) / scale),
                bearingY: Float(Double(glyphHeight - padding) / scale),
                advance: Float(advance / scale)
            )

            glyphs[char] = metrics

            cursorX += glyphWidth + 1
            rowHeight = max(rowHeight, glyphHeight)

            isDirty = true
            version += 1
        }

        private func renderGlyphToPixels(
            string: String, width: Int, height: Int, padding: Int
        ) -> [UInt8] {
            var canvasValue = canvas.jsValue
            // Resizing resets all context state, so reconfigure afterwards.
            canvasValue.width = .number(Double(width))
            canvasValue.height = .number(Double(height))

            var ctx = context.jsValue
            ctx.font = .string(cssFont)
            ctx.textBaseline = .string("top")
            ctx.fillStyle = .string("white")

            _ = context.clearRect!(0, 0, width, height)
            _ = context.fillText!(string, padding, padding)

            guard let imageData = context.getImageData!(0, 0, width, height).object,
                let clampedArray = imageData.data.object,
                let buffer = clampedArray.buffer.object
            else {
                return [UInt8](repeating: 0, count: width * height * 4)
            }

            let uint8Array = JSObject.global.Uint8Array.function!.new(buffer)
            let typed = JSTypedArray<UInt8>(unsafelyWrapping: uint8Array)
            return typed.withUnsafeBytes { Array($0) }
        }

        private func copyToAtlas(pixels: [UInt8], x: Int, y: Int, width: Int, height: Int) {
            for row in 0..<height {
                let srcOffset = row * width * 4
                let dstOffset = ((y + row) * atlasWidth + x) * 4
                for i in 0..<(width * 4) {
                    atlasPixels[dstOffset + i] = pixels[srcOffset + i]
                }
            }
        }

        private func growAtlas() {
            let newWidth = atlasWidth * 2
            let newHeight = atlasHeight * 2
            var newPixels = [UInt8](repeating: 0, count: newWidth * newHeight * 4)

            for row in 0..<atlasHeight {
                let srcOffset = row * atlasWidth * 4
                let dstOffset = row * newWidth * 4
                for i in 0..<(atlasWidth * 4) {
                    newPixels[dstOffset + i] = atlasPixels[srcOffset + i]
                }
            }

            atlasWidth = newWidth
            atlasHeight = newHeight
            atlasPixels = newPixels

            for (char, metrics) in glyphs {
                glyphs[char] = GlyphMetrics(
                    u0: metrics.u0 / 2, v0: metrics.v0 / 2,
                    u1: metrics.u1 / 2, v1: metrics.v1 / 2,
                    width: metrics.width, height: metrics.height,
                    bearingX: metrics.bearingX, bearingY: metrics.bearingY,
                    advance: metrics.advance
                )
            }

            isDirty = true
            version += 1
        }
    }

    @MainActor
    final class WebGlyphAtlasManager {
        static let shared = WebGlyphAtlasManager()

        private var atlases: [UInt32: WebGlyphAtlas] = [:]

        private init() {}

        func getAtlas(for font: Font) -> WebGlyphAtlas {
            if let existing = atlases[font.id] {
                return existing
            }

            let scale = JSObject.global.devicePixelRatio.number ?? 2.0
            let atlas = WebGlyphAtlas(font: font, scale: scale)
            atlases[font.id] = atlas
            return atlas
        }
    }
#endif

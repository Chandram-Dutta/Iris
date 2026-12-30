#if os(WASI)
    import Foundation
    import JavaScriptKit

    /// Builds a JS object literal from a heterogeneous Swift dictionary.
    /// (Bare dictionary literals with mixed value types fail to infer
    /// `[String: ConvertibleToJSValue]`, so the parameter provides the type.)
    private func jsObject(_ dictionary: [String: ConvertibleToJSValue]) -> JSValue {
        dictionary.jsValue
    }

    private func jsArray(_ array: [ConvertibleToJSValue]) -> JSValue {
        array.jsValue
    }

    /// WebGPU implementation of the Iris renderer.
    ///
    /// Mirrors the Metal `Renderer` method-for-method, with one structural
    /// difference: per-draw transforms are baked into the vertex positions on
    /// the CPU (clip-space output), so non-textured pipelines need no bind
    /// groups at all.
    @MainActor
    final class WebGPURenderer: RendererBackend {
        private let device: JSObject
        private let queue: JSObject
        private let context: JSObject
        private let canvasFormat: JSValue
        private let config: WindowConfig

        private let shaderModule: JSObject
        private let emptyPipelineLayout: JSObject
        private let texturePipelineLayout: JSObject
        private let textureBindGroupLayout: JSObject
        private let nearestSampler: JSObject
        private let linearSampler: JSObject

        private var pipelines: [PipelineKey: JSObject] = [:]

        private var imageBindGroups: [UInt32: JSObject] = [:]
        private var glyphAtlasBindGroups: [UInt32: (bindGroup: JSObject, version: UInt32)] = [:]

        /// A run of consecutive draws sharing a pipeline and texture, issued as
        /// one draw call.
        private struct Batch {
            let key: PipelineKey
            let bindGroup: JSObject?
            let byteOffset: Int
            var vertexCount: Int
        }

        // Rebuilt every frame, then uploaded in a single write: crossing into
        // JavaScript for each shape dominates the frame time otherwise.
        private var frameVertices: [Float] = []
        private var frameBatches: [Batch] = []
        private var vertexBuffer: JSObject?
        private var vertexBufferCapacity = 0

        private var currentBlendMode: BlendMode = .normal

        private let defaultClearColor = Color(r: 0, g: 0, b: 0, a: 1)

        private struct PipelineKey: Hashable {
            enum Kind {
                case color, texture, text, circle, strokeCircle, gradientLinear, gradientRadial
            }
            let kind: Kind
            let blendMode: BlendMode
        }

        static func create(canvas: JSObject, config: WindowConfig) async -> WebGPURenderer? {
            guard let gpu = JSObject.global.navigator.gpu.object else {
                print("[WebGPURenderer] navigator.gpu is unavailable")
                return nil
            }

            guard let adapterPromiseObject = gpu.requestAdapter!().object,
                let adapterPromise = JSPromise(adapterPromiseObject),
                let adapter = (try? await adapterPromise.value())?.object
            else {
                print("[WebGPURenderer] requestAdapter failed")
                return nil
            }

            guard let devicePromiseObject = adapter.requestDevice!().object,
                let devicePromise = JSPromise(devicePromiseObject),
                let device = (try? await devicePromise.value())?.object
            else {
                print("[WebGPURenderer] requestDevice failed")
                return nil
            }

            guard let context = canvas.getContext!("webgpu").object else {
                print("[WebGPURenderer] getContext(\"webgpu\") failed")
                return nil
            }

            let format = gpu.getPreferredCanvasFormat!()
            _ = context.configure!(
                jsObject([
                    "device": device,
                    "format": format,
                    "alphaMode": "opaque",
                ]))

            return WebGPURenderer(
                device: device, context: context, canvasFormat: format, config: config)
        }

        private init(
            device: JSObject, context: JSObject, canvasFormat: JSValue, config: WindowConfig
        ) {
            self.device = device
            self.queue = device.queue.object!
            self.context = context
            self.canvasFormat = canvasFormat
            self.config = config

            self.shaderModule = device.createShaderModule!(
                jsObject(["code": WGSLShaders.source])
            ).object!

            let fragmentStage: JSValue = JSObject.global.GPUShaderStage.FRAGMENT
            self.textureBindGroupLayout = device.createBindGroupLayout!(
                jsObject([
                    "entries": jsArray([
                        jsObject([
                            "binding": 0,
                            "visibility": fragmentStage,
                            "sampler": jsObject([:]),
                        ]),
                        jsObject([
                            "binding": 1,
                            "visibility": fragmentStage,
                            "texture": jsObject([:]),
                        ]),
                    ])
                ])
            ).object!

            self.emptyPipelineLayout = device.createPipelineLayout!(
                jsObject(["bindGroupLayouts": jsArray([])])
            ).object!

            self.texturePipelineLayout = device.createPipelineLayout!(
                jsObject(["bindGroupLayouts": jsArray([textureBindGroupLayout])])
            ).object!

            self.nearestSampler = device.createSampler!(
                jsObject([
                    "magFilter": "nearest",
                    "minFilter": "nearest",
                    "addressModeU": "clamp-to-edge",
                    "addressModeV": "clamp-to-edge",
                ])
            ).object!

            self.linearSampler = device.createSampler!(
                jsObject([
                    "magFilter": "linear",
                    "minFilter": "linear",
                    "addressModeU": "clamp-to-edge",
                    "addressModeV": "clamp-to-edge",
                ])
            ).object!
        }

        // MARK: - Pipelines

        private func vertexBufferLayout(for kind: PipelineKey.Kind) -> JSValue {
            func attribute(_ location: Int, _ format: String, _ offset: Int) -> JSValue {
                jsObject([
                    "shaderLocation": location,
                    "format": format,
                    "offset": offset,
                ])
            }

            let stride: Int
            let attributes: [ConvertibleToJSValue]
            switch kind {
            case .color:
                stride = 24
                attributes = [
                    attribute(0, "float32x2", 0),
                    attribute(1, "float32x4", 8),
                ]
            case .texture:
                stride = 16
                attributes = [
                    attribute(0, "float32x2", 0),
                    attribute(1, "float32x2", 8),
                ]
            case .text:
                stride = 32
                attributes = [
                    attribute(0, "float32x2", 0),
                    attribute(1, "float32x2", 8),
                    attribute(2, "float32x4", 16),
                ]
            case .circle:
                stride = 32
                attributes = [
                    attribute(0, "float32x2", 0),
                    attribute(1, "float32x2", 8),
                    attribute(2, "float32x4", 16),
                ]
            case .strokeCircle:
                stride = 36
                attributes = [
                    attribute(0, "float32x2", 0),
                    attribute(1, "float32x2", 8),
                    attribute(2, "float32x4", 16),
                    attribute(3, "float32", 32),
                ]
            case .gradientLinear, .gradientRadial:
                stride = 64
                attributes = [
                    attribute(0, "float32x2", 0),
                    attribute(1, "float32x2", 8),
                    attribute(2, "float32x4", 16),
                    attribute(3, "float32x4", 32),
                    attribute(4, "float32x4", 48),
                ]
            }

            return jsObject([
                "arrayStride": stride,
                "attributes": jsArray(attributes),
            ])
        }

        private func blendState(for mode: BlendMode) -> JSValue {
            let color: JSValue
            let alpha: JSValue
            switch mode {
            case .normal:
                color = jsObject([
                    "srcFactor": "src-alpha", "dstFactor": "one-minus-src-alpha",
                    "operation": "add",
                ])
                alpha = jsObject([
                    "srcFactor": "one", "dstFactor": "one-minus-src-alpha", "operation": "add",
                ])
            case .additive:
                color = jsObject([
                    "srcFactor": "src-alpha", "dstFactor": "one", "operation": "add",
                ])
                alpha = jsObject(["srcFactor": "one", "dstFactor": "one", "operation": "add"])
            case .multiply:
                color = jsObject(["srcFactor": "dst", "dstFactor": "zero", "operation": "add"])
                alpha = jsObject([
                    "srcFactor": "one", "dstFactor": "one-minus-src-alpha", "operation": "add",
                ])
            }
            return jsObject(["color": color, "alpha": alpha])
        }

        private func entryPoints(for kind: PipelineKey.Kind) -> (vertex: String, fragment: String) {
            switch kind {
            case .color: return ("vs_color", "fs_color")
            case .texture: return ("vs_texture", "fs_texture")
            case .text: return ("vs_text", "fs_text")
            case .circle: return ("vs_circle", "fs_circle")
            case .strokeCircle: return ("vs_stroke_circle", "fs_stroke_circle")
            case .gradientLinear: return ("vs_gradient", "fs_gradient_linear")
            case .gradientRadial: return ("vs_gradient", "fs_gradient_radial")
            }
        }

        private func pipeline(for key: PipelineKey) -> JSObject? {
            let kind = key.kind
            let blendMode = key.blendMode
            if let cached = pipelines[key] {
                return cached
            }

            let usesTexture = (kind == .texture || kind == .text)
            let layout = usesTexture ? texturePipelineLayout : emptyPipelineLayout
            let (vertexEntry, fragmentEntry) = entryPoints(for: kind)

            let descriptor = jsObject([
                "layout": layout,
                "vertex": jsObject([
                    "module": shaderModule,
                    "entryPoint": vertexEntry,
                    "buffers": jsArray([vertexBufferLayout(for: kind)]),
                ]),
                "fragment": jsObject([
                    "module": shaderModule,
                    "entryPoint": fragmentEntry,
                    "targets": jsArray([
                        jsObject([
                            "format": canvasFormat,
                            "blend": blendState(for: blendMode),
                        ])
                    ]),
                ]),
                "primitive": jsObject(["topology": "triangle-list"]),
            ])

            guard let pipeline = device.createRenderPipeline!(descriptor).object else {
                print("[WebGPURenderer] Failed to create pipeline for \(kind) \(blendMode)")
                return nil
            }
            pipelines[key] = pipeline
            return pipeline
        }

        // MARK: - Render

        func render(commands: [DrawCommand]) {
            let clearColor = findClearColor(in: commands)

            frameVertices.removeAll(keepingCapacity: true)
            frameBatches.removeAll(keepingCapacity: true)
            currentBlendMode = .normal

            let screenWidth = Float(config.width)
            let screenHeight = Float(config.height)

            // Same orthographic projection as the Metal renderer; WebGPU's
            // clip space matches Metal's.
            let projectionMatrix = matrix_float4x4(
                columns: (
                    SIMD4<Float>(2.0 / screenWidth, 0, 0, 0),
                    SIMD4<Float>(0, -2.0 / screenHeight, 0, 0),
                    SIMD4<Float>(0, 0, 1, 0),
                    SIMD4<Float>(-1, 1, 0, 1)
                ))

            for command in commands {
                switch command {
                case .clear:
                    break
                case .setBlendMode(let mode):
                    currentBlendMode = mode
                case .fillRect(let x, let y, let width, let height, let color, let transform):
                    drawRect(
                        x: x, y: y, width: width, height: height, color: color,
                        transform: transform, projection: projectionMatrix)
                case .fillCircle(let x, let y, let radius, let color, let transform):
                    drawCircle(
                        x: x, y: y, radius: radius, color: color,
                        transform: transform, projection: projectionMatrix)
                case .drawLine(let x1, let y1, let x2, let y2, let width, let color, let transform):
                    drawLine(
                        x1: x1, y1: y1, x2: x2, y2: y2, width: width,
                        color: color, transform: transform, projection: projectionMatrix)
                case .fillPolygon(let points, let color, let transform):
                    drawPolygon(
                        points: points, color: color, transform: transform,
                        projection: projectionMatrix)
                case .strokeCircle(let x, let y, let radius, let width, let color, let transform):
                    drawStrokeCircle(
                        x: x, y: y, radius: radius, width: width, color: color,
                        transform: transform, projection: projectionMatrix)
                case .strokeRect(
                    let x, let y, let width, let height, let strokeWidth, let color, let transform):
                    drawStrokeRect(
                        x: x, y: y, width: width, height: height, strokeWidth: strokeWidth,
                        color: color, transform: transform, projection: projectionMatrix)
                case .strokePolygon(let points, let width, let color, let transform):
                    drawStrokePolygon(
                        points: points, width: width, color: color,
                        transform: transform, projection: projectionMatrix)
                case .fillRectGradient(
                    let x, let y, let width, let height, let gradient, let transform):
                    drawRectGradient(
                        x: x, y: y, width: width, height: height, gradient: gradient,
                        transform: transform, projection: projectionMatrix)
                case .drawImage(let image, let x, let y, let transform):
                    drawImage(
                        image: image, x: x, y: y, transform: transform,
                        projection: projectionMatrix)
                case .drawText(let text, let x, let y, let font, let color, let transform):
                    drawText(
                        text: text, x: x, y: y, font: font, color: color,
                        transform: transform, projection: projectionMatrix)
                }
            }

            guard let encoder = device.createCommandEncoder!().object,
                let view = context.getCurrentTexture!().createView().object
            else { return }

            let passDescriptor = jsObject([
                "colorAttachments": jsArray([
                    jsObject([
                        "view": view,
                        "loadOp": "clear",
                        "storeOp": "store",
                        "clearValue": jsObject([
                            "r": Double(clearColor.r), "g": Double(clearColor.g),
                            "b": Double(clearColor.b), "a": Double(clearColor.a),
                        ]),
                    ])
                ])
            ])

            guard let pass = encoder.beginRenderPass!(passDescriptor).object else { return }
            encodeBatches(into: pass)
            _ = pass.end!()
            _ = queue.submit!(jsArray([encoder.finish!()]))
        }

        private func encodeBatches(into pass: JSObject) {
            guard !frameBatches.isEmpty, let buffer = uploadFrameVertices() else { return }

            for batch in frameBatches {
                guard let pipeline = pipeline(for: batch.key) else { continue }
                _ = pass.setPipeline!(pipeline)
                if let bindGroup = batch.bindGroup {
                    _ = pass.setBindGroup!(0, bindGroup)
                }
                _ = pass.setVertexBuffer!(0, buffer, batch.byteOffset)
                _ = pass.draw!(batch.vertexCount)
            }
        }

        /// Reuses one buffer across frames, growing it when a frame needs more.
        /// Queue writes are ordered with submits, so earlier frames are safe.
        private func uploadFrameVertices() -> JSObject? {
            let byteCount = frameVertices.count * MemoryLayout<Float>.stride

            if byteCount > vertexBufferCapacity {
                let capacity = max(byteCount, vertexBufferCapacity * 2, 64 * 1024)
                let usage = JSObject.global.GPUBufferUsage
                let usageFlags = (usage.VERTEX.number ?? 32) + (usage.COPY_DST.number ?? 8)
                guard
                    let created = device.createBuffer!(
                        jsObject(["size": capacity, "usage": usageFlags])
                    ).object
                else { return nil }
                if let old = vertexBuffer {
                    _ = old.destroy!()
                }
                vertexBuffer = created
                vertexBufferCapacity = capacity
            }

            guard let vertexBuffer else { return nil }
            _ = queue.writeBuffer!(vertexBuffer, 0, JSTypedArray<Float>(frameVertices))
            return vertexBuffer
        }

        private func findClearColor(in commands: [DrawCommand]) -> Color {
            for command in commands {
                if case .clear(let color) = command {
                    return color
                }
            }
            return defaultClearColor
        }

        // MARK: - Draw helpers

        /// Transforms a point by an affine MVP matrix into clip space.
        /// (w is always 1 for Iris's 2D affine transforms.)
        private func clipPoint(_ m: matrix_float4x4, _ x: Float, _ y: Float) -> (Float, Float) {
            (
                m.columns.0.x * x + m.columns.1.x * y + m.columns.3.x,
                m.columns.0.y * x + m.columns.1.y * y + m.columns.3.y
            )
        }

        private func submitVertices(
            _ vertices: [Float], kind: PipelineKey.Kind, vertexCount: Int,
            bindGroup: JSObject? = nil
        ) {
            let key = PipelineKey(kind: kind, blendMode: currentBlendMode)

            // Only adjacent draws merge, which preserves painter's order.
            if let last = frameBatches.last, last.key == key, last.bindGroup === bindGroup {
                frameBatches[frameBatches.count - 1].vertexCount += vertexCount
            } else {
                frameBatches.append(
                    Batch(
                        key: key, bindGroup: bindGroup,
                        byteOffset: frameVertices.count * MemoryLayout<Float>.stride,
                        vertexCount: vertexCount))
            }
            frameVertices.append(contentsOf: vertices)
        }

        private func drawRect(
            x: Float, y: Float, width: Float, height: Float, color: Color,
            transform: matrix_float4x4, projection: matrix_float4x4
        ) {
            let mvp = matrix_multiply(projection, transform)
            let p1 = clipPoint(mvp, x, y + height)
            let p2 = clipPoint(mvp, x + width, y + height)
            let p3 = clipPoint(mvp, x + width, y)
            let p4 = clipPoint(mvp, x, y)

            let vertices: [Float] = [
                p1.0, p1.1, color.r, color.g, color.b, color.a,
                p2.0, p2.1, color.r, color.g, color.b, color.a,
                p3.0, p3.1, color.r, color.g, color.b, color.a,
                p1.0, p1.1, color.r, color.g, color.b, color.a,
                p3.0, p3.1, color.r, color.g, color.b, color.a,
                p4.0, p4.1, color.r, color.g, color.b, color.a,
            ]
            submitVertices(vertices, kind: .color, vertexCount: 6)
        }

        private func drawCircle(
            x: Float, y: Float, radius: Float, color: Color,
            transform: matrix_float4x4, projection: matrix_float4x4
        ) {
            let mvp = matrix_multiply(projection, transform)
            let size = radius * 2
            let startX = x - radius
            let startY = y - radius

            let p1 = clipPoint(mvp, startX, startY + size)
            let p2 = clipPoint(mvp, startX + size, startY + size)
            let p3 = clipPoint(mvp, startX + size, startY)
            let p4 = clipPoint(mvp, startX, startY)

            let vertices: [Float] = [
                p1.0, p1.1, 0.0, 1.0, color.r, color.g, color.b, color.a,
                p2.0, p2.1, 1.0, 1.0, color.r, color.g, color.b, color.a,
                p3.0, p3.1, 1.0, 0.0, color.r, color.g, color.b, color.a,
                p1.0, p1.1, 0.0, 1.0, color.r, color.g, color.b, color.a,
                p3.0, p3.1, 1.0, 0.0, color.r, color.g, color.b, color.a,
                p4.0, p4.1, 0.0, 0.0, color.r, color.g, color.b, color.a,
            ]
            submitVertices(vertices, kind: .circle, vertexCount: 6)
        }

        private func drawLine(
            x1: Float, y1: Float, x2: Float, y2: Float, width: Float, color: Color,
            transform: matrix_float4x4, projection: matrix_float4x4
        ) {
            let dx = x2 - x1
            let dy = y2 - y1
            let length = sqrt(dx * dx + dy * dy)
            guard length > 0 else { return }

            let angle = atan2(dy, dx)
            let cx = (x1 + x2) / 2
            let cy = (y1 + y2) / 2

            let halfW = length / 2
            let halfH = width / 2

            let c = cos(angle)
            let s = sin(angle)

            func rotatePoint(_ px: Float, _ py: Float) -> (Float, Float) {
                (px * c - py * s + cx, px * s + py * c + cy)
            }

            let mvp = matrix_multiply(projection, transform)
            let p1 = rotatePoint(-halfW, -halfH)
            let p2 = rotatePoint(halfW, -halfH)
            let p3 = rotatePoint(halfW, halfH)
            let p4 = rotatePoint(-halfW, halfH)

            let c1 = clipPoint(mvp, p1.0, p1.1)
            let c2 = clipPoint(mvp, p2.0, p2.1)
            let c3 = clipPoint(mvp, p3.0, p3.1)
            let c4 = clipPoint(mvp, p4.0, p4.1)

            let vertices: [Float] = [
                c4.0, c4.1, color.r, color.g, color.b, color.a,
                c3.0, c3.1, color.r, color.g, color.b, color.a,
                c2.0, c2.1, color.r, color.g, color.b, color.a,
                c4.0, c4.1, color.r, color.g, color.b, color.a,
                c2.0, c2.1, color.r, color.g, color.b, color.a,
                c1.0, c1.1, color.r, color.g, color.b, color.a,
            ]
            submitVertices(vertices, kind: .color, vertexCount: 6)
        }

        private func drawPolygon(
            points: [SIMD2<Float>], color: Color,
            transform: matrix_float4x4, projection: matrix_float4x4
        ) {
            guard points.count >= 3 else { return }

            let triangleIndices = PolygonTriangulator.triangulate(points)
            guard !triangleIndices.isEmpty else { return }

            let mvp = matrix_multiply(projection, transform)
            var vertices: [Float] = []
            vertices.reserveCapacity(triangleIndices.count * 6)

            for index in triangleIndices {
                let p = points[index]
                let clipped = clipPoint(mvp, p.x, p.y)
                vertices.append(contentsOf: [
                    clipped.0, clipped.1, color.r, color.g, color.b, color.a,
                ])
            }
            submitVertices(vertices, kind: .color, vertexCount: vertices.count / 6)
        }

        private func drawStrokeCircle(
            x: Float, y: Float, radius: Float, width: Float, color: Color,
            transform: matrix_float4x4, projection: matrix_float4x4
        ) {
            let mvp = matrix_multiply(projection, transform)
            let size = radius * 2
            let innerRadius = radius - width
            let normalizedInnerRadius = innerRadius / (radius * 2.0)

            let startX = x - radius
            let startY = y - radius

            let p1 = clipPoint(mvp, startX, startY + size)
            let p2 = clipPoint(mvp, startX + size, startY + size)
            let p3 = clipPoint(mvp, startX + size, startY)
            let p4 = clipPoint(mvp, startX, startY)

            let r = color.r
            let g = color.g
            let b = color.b
            let a = color.a

            let vertices: [Float] = [
                p1.0, p1.1, 0.0, 1.0, r, g, b, a, normalizedInnerRadius,
                p2.0, p2.1, 1.0, 1.0, r, g, b, a, normalizedInnerRadius,
                p3.0, p3.1, 1.0, 0.0, r, g, b, a, normalizedInnerRadius,
                p1.0, p1.1, 0.0, 1.0, r, g, b, a, normalizedInnerRadius,
                p3.0, p3.1, 1.0, 0.0, r, g, b, a, normalizedInnerRadius,
                p4.0, p4.1, 0.0, 0.0, r, g, b, a, normalizedInnerRadius,
            ]
            submitVertices(vertices, kind: .strokeCircle, vertexCount: 6)
        }

        private func drawStrokeRect(
            x: Float, y: Float, width: Float, height: Float, strokeWidth: Float, color: Color,
            transform: matrix_float4x4, projection: matrix_float4x4
        ) {
            drawLine(
                x1: x, y1: y, x2: x + width, y2: y, width: strokeWidth,
                color: color, transform: transform, projection: projection)
            drawLine(
                x1: x + width, y1: y, x2: x + width, y2: y + height, width: strokeWidth,
                color: color, transform: transform, projection: projection)
            drawLine(
                x1: x + width, y1: y + height, x2: x, y2: y + height, width: strokeWidth,
                color: color, transform: transform, projection: projection)
            drawLine(
                x1: x, y1: y + height, x2: x, y2: y, width: strokeWidth,
                color: color, transform: transform, projection: projection)
        }

        private func drawStrokePolygon(
            points: [SIMD2<Float>], width: Float, color: Color,
            transform: matrix_float4x4, projection: matrix_float4x4
        ) {
            guard points.count >= 2 else { return }

            for i in 0..<points.count {
                let p1 = points[i]
                let p2 = points[(i + 1) % points.count]
                drawLine(
                    x1: p1.x, y1: p1.y, x2: p2.x, y2: p2.y, width: width,
                    color: color, transform: transform, projection: projection)
            }
        }

        private func drawRectGradient(
            x: Float, y: Float, width: Float, height: Float, gradient: Gradient,
            transform: matrix_float4x4, projection: matrix_float4x4
        ) {
            let kind: PipelineKey.Kind
            let c1: Color
            let c2: Color
            // Read by the gradient fragment shaders; see GradientOut.
            let geometry: [Float]
            switch gradient {
            case .linear(let startX, let startY, let endX, let endY, let startColor, let endColor):
                kind = .gradientLinear
                c1 = startColor
                c2 = endColor
                geometry = [startX, startY, endX, endY]
            case .radial(let centerX, let centerY, let radius, let innerColor, let outerColor):
                kind = .gradientRadial
                c1 = innerColor
                c2 = outerColor
                geometry = [centerX, centerY, radius, 0]
            }

            let mvp = matrix_multiply(projection, transform)
            let perRect = [c1.r, c1.g, c1.b, c1.a, c2.r, c2.g, c2.b, c2.a] + geometry
            let corners: [(Float, Float)] = [
                (x, y + height), (x + width, y + height), (x + width, y),
                (x, y + height), (x + width, y), (x, y),
            ]

            var vertices: [Float] = []
            vertices.reserveCapacity(corners.count * 16)
            for corner in corners {
                let clip = clipPoint(mvp, corner.0, corner.1)
                vertices.append(contentsOf: [clip.0, clip.1, corner.0, corner.1])
                vertices.append(contentsOf: perRect)
            }
            submitVertices(vertices, kind: kind, vertexCount: 6)
        }

        // MARK: - Images

        private func drawImage(
            image: Image, x: Float, y: Float,
            transform: matrix_float4x4, projection: matrix_float4x4
        ) {
            guard let imageData = ImageCache.shared.getData(for: image),
                let bindGroup = getOrCreateImageBindGroup(for: image, imageData: imageData)
            else { return }

            let width = Float(imageData.width)
            let height = Float(imageData.height)

            let mvp = matrix_multiply(projection, transform)
            let p1 = clipPoint(mvp, x, y + height)
            let p2 = clipPoint(mvp, x + width, y + height)
            let p3 = clipPoint(mvp, x + width, y)
            let p4 = clipPoint(mvp, x, y)

            let vertices: [Float] = [
                p1.0, p1.1, 0.0, 1.0,
                p2.0, p2.1, 1.0, 1.0,
                p3.0, p3.1, 1.0, 0.0,
                p1.0, p1.1, 0.0, 1.0,
                p3.0, p3.1, 1.0, 0.0,
                p4.0, p4.1, 0.0, 0.0,
            ]
            submitVertices(vertices, kind: .texture, vertexCount: 6, bindGroup: bindGroup)
        }

        private func getOrCreateImageBindGroup(
            for image: Image, imageData: ImageData
        ) -> JSObject? {
            if let cached = imageBindGroups[image.id] {
                return cached
            }

            guard
                let texture = createTexture(
                    width: imageData.width, height: imageData.height, pixels: imageData.pixels),
                let bindGroup = makeTextureBindGroup(texture: texture, sampler: nearestSampler)
            else { return nil }

            imageBindGroups[image.id] = bindGroup
            return bindGroup
        }

        // MARK: - Text

        private func drawText(
            text: String, x: Float, y: Float, font: Font, color: Color,
            transform: matrix_float4x4, projection: matrix_float4x4
        ) {
            let atlas = WebGlyphAtlasManager.shared.getAtlas(for: font)
            atlas.ensureGlyphs(for: text)

            guard let bindGroup = getOrUpdateAtlasBindGroup(for: font, atlas: atlas) else {
                return
            }

            let mvp = matrix_multiply(projection, transform)

            var vertices: [Float] = []
            var cursorX = x
            let cursorY = y + font.size

            let r = color.r
            let g = color.g
            let b = color.b
            let a = color.a

            for char in text {
                guard let metrics = atlas.getMetrics(for: char) else { continue }

                if metrics.width <= 0 || metrics.height <= 0 {
                    cursorX += metrics.advance
                    continue
                }

                let glyphX = cursorX + metrics.bearingX
                let glyphY = cursorY - metrics.bearingY
                let glyphW = metrics.width
                let glyphH = metrics.height

                let c1 = clipPoint(mvp, glyphX, glyphY + glyphH)
                let c2 = clipPoint(mvp, glyphX + glyphW, glyphY + glyphH)
                let c3 = clipPoint(mvp, glyphX + glyphW, glyphY)
                let c4 = clipPoint(mvp, glyphX, glyphY)

                let u0 = metrics.u0
                let v0 = metrics.v0
                let u1 = metrics.u1
                let v1 = metrics.v1

                vertices.append(contentsOf: [
                    c1.0, c1.1, u0, v1, r, g, b, a,
                    c2.0, c2.1, u1, v1, r, g, b, a,
                    c3.0, c3.1, u1, v0, r, g, b, a,
                    c1.0, c1.1, u0, v1, r, g, b, a,
                    c3.0, c3.1, u1, v0, r, g, b, a,
                    c4.0, c4.1, u0, v0, r, g, b, a,
                ])

                cursorX += metrics.advance
            }

            guard !vertices.isEmpty else { return }
            submitVertices(
                vertices, kind: .text, vertexCount: vertices.count / 8, bindGroup: bindGroup)
        }

        private func getOrUpdateAtlasBindGroup(for font: Font, atlas: WebGlyphAtlas) -> JSObject? {
            if let cached = glyphAtlasBindGroups[font.id], cached.version == atlas.version {
                return cached.bindGroup
            }

            let atlasData = atlas.getAtlasData()
            guard
                let texture = createTexture(
                    width: atlasData.width, height: atlasData.height, pixels: atlasData.pixels),
                let bindGroup = makeTextureBindGroup(texture: texture, sampler: linearSampler)
            else { return nil }

            glyphAtlasBindGroups[font.id] = (bindGroup, atlas.version)
            return bindGroup
        }

        // MARK: - Texture helpers

        private func createTexture(width: Int, height: Int, pixels: [UInt8]) -> JSObject? {
            let usage = JSObject.global.GPUTextureUsage
            let usageFlags = (usage.TEXTURE_BINDING.number ?? 4) + (usage.COPY_DST.number ?? 2)
            guard
                let texture = device.createTexture!(
                    jsObject([
                        "size": jsArray([width, height]),
                        "format": "rgba8unorm",
                        "usage": usageFlags,
                    ])).object
            else { return nil }

            _ = queue.writeTexture!(
                jsObject(["texture": texture]),
                JSTypedArray<UInt8>(pixels),
                jsObject(["bytesPerRow": width * 4]),
                jsArray([width, height])
            )
            return texture
        }

        private func makeTextureBindGroup(texture: JSObject, sampler: JSObject) -> JSObject? {
            guard let view = texture.createView!().object else { return nil }
            return device.createBindGroup!(
                jsObject([
                    "layout": textureBindGroupLayout,
                    "entries": jsArray([
                        jsObject(["binding": 0, "resource": sampler]),
                        jsObject(["binding": 1, "resource": view]),
                    ]),
                ])).object
        }
    }
#endif

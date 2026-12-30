#if os(WASI)
    /// WGSL translations of the Metal shaders in Renderer.swift.
    ///
    /// Vertex positions are already transformed to clip space on the CPU
    /// (WebGPU has no equivalent of Metal's `setVertexBytes` for per-draw
    /// uniforms), so every vertex stage is a pass-through.
    enum WGSLShaders {
        static let source = """
            // --- Color ---

            struct ColorOut {
                @builtin(position) position: vec4f,
                @location(0) color: vec4f,
            }

            @vertex
            fn vs_color(@location(0) position: vec2f, @location(1) color: vec4f) -> ColorOut {
                var out: ColorOut;
                out.position = vec4f(position, 0.0, 1.0);
                out.color = color;
                return out;
            }

            @fragment
            fn fs_color(in: ColorOut) -> @location(0) vec4f {
                return in.color;
            }

            // --- Texture ---

            @group(0) @binding(0) var smp: sampler;
            @group(0) @binding(1) var tex: texture_2d<f32>;

            struct TextureOut {
                @builtin(position) position: vec4f,
                @location(0) texCoord: vec2f,
            }

            @vertex
            fn vs_texture(@location(0) position: vec2f, @location(1) texCoord: vec2f) -> TextureOut {
                var out: TextureOut;
                out.position = vec4f(position, 0.0, 1.0);
                out.texCoord = texCoord;
                return out;
            }

            @fragment
            fn fs_texture(in: TextureOut) -> @location(0) vec4f {
                return textureSample(tex, smp, in.texCoord);
            }

            // --- Text ---

            struct TextOut {
                @builtin(position) position: vec4f,
                @location(0) texCoord: vec2f,
                @location(1) color: vec4f,
            }

            @vertex
            fn vs_text(
                @location(0) position: vec2f,
                @location(1) texCoord: vec2f,
                @location(2) color: vec4f
            ) -> TextOut {
                var out: TextOut;
                out.position = vec4f(position, 0.0, 1.0);
                out.texCoord = texCoord;
                out.color = color;
                return out;
            }

            @fragment
            fn fs_text(in: TextOut) -> @location(0) vec4f {
                let sampled = textureSample(tex, smp, in.texCoord);
                return vec4f(in.color.rgb, in.color.a * sampled.a);
            }

            // --- Circle ---

            struct CircleOut {
                @builtin(position) position: vec4f,
                @location(0) uv: vec2f,
                @location(1) color: vec4f,
            }

            @vertex
            fn vs_circle(
                @location(0) position: vec2f,
                @location(1) uv: vec2f,
                @location(2) color: vec4f
            ) -> CircleOut {
                var out: CircleOut;
                out.position = vec4f(position, 0.0, 1.0);
                out.uv = uv;
                out.color = color;
                return out;
            }

            @fragment
            fn fs_circle(in: CircleOut) -> @location(0) vec4f {
                let center = vec2f(0.5, 0.5);
                let dist = distance(in.uv, center);
                if dist > 0.5 {
                    discard;
                }
                let delta = fwidth(dist);
                let alpha = 1.0 - smoothstep(0.5 - delta, 0.5, dist);
                return vec4f(in.color.rgb, in.color.a * alpha);
            }

            // --- Stroke circle (annulus/ring) ---

            struct StrokeCircleOut {
                @builtin(position) position: vec4f,
                @location(0) uv: vec2f,
                @location(1) color: vec4f,
                @location(2) innerRadius: f32,
            }

            @vertex
            fn vs_stroke_circle(
                @location(0) position: vec2f,
                @location(1) uv: vec2f,
                @location(2) color: vec4f,
                @location(3) innerRadius: f32
            ) -> StrokeCircleOut {
                var out: StrokeCircleOut;
                out.position = vec4f(position, 0.0, 1.0);
                out.uv = uv;
                out.color = color;
                out.innerRadius = innerRadius;
                return out;
            }

            @fragment
            fn fs_stroke_circle(in: StrokeCircleOut) -> @location(0) vec4f {
                let center = vec2f(0.5, 0.5);
                let dist = distance(in.uv, center);
                if dist > 0.5 {
                    discard;
                }
                if dist < in.innerRadius {
                    discard;
                }
                let delta = fwidth(dist);
                let alphaOuter = 1.0 - smoothstep(0.5 - delta, 0.5, dist);
                let alphaInner = smoothstep(in.innerRadius - delta, in.innerRadius, dist);
                let alpha = alphaOuter * alphaInner;
                return vec4f(in.color.rgb, in.color.a * alpha);
            }

            // --- Gradient ---

            // geometry is linear: (startX, startY, endX, endY), or radial:
            // (centerX, centerY, radius, unused). It shares the rect's
            // untransformed space with localPosition, so transforms rotate and
            // scale the gradient along with its rect.
            struct GradientOut {
                @builtin(position) position: vec4f,
                @location(0) localPosition: vec2f,
                @location(1) color1: vec4f,
                @location(2) color2: vec4f,
                @location(3) @interpolate(flat) geometry: vec4f,
            }

            @vertex
            fn vs_gradient(
                @location(0) position: vec2f,
                @location(1) localPosition: vec2f,
                @location(2) color1: vec4f,
                @location(3) color2: vec4f,
                @location(4) geometry: vec4f
            ) -> GradientOut {
                var out: GradientOut;
                out.position = vec4f(position, 0.0, 1.0);
                out.localPosition = localPosition;
                out.color1 = color1;
                out.color2 = color2;
                out.geometry = geometry;
                return out;
            }

            @fragment
            fn fs_gradient_linear(in: GradientOut) -> @location(0) vec4f {
                let start = in.geometry.xy;
                let axis = in.geometry.zw - start;
                let axisLengthSquared = dot(axis, axis);
                if axisLengthSquared <= 0.0 {
                    return in.color1; // Degenerate gradient: start and end coincide.
                }
                let t = clamp(dot(in.localPosition - start, axis) / axisLengthSquared, 0.0, 1.0);
                return mix(in.color1, in.color2, t);
            }

            @fragment
            fn fs_gradient_radial(in: GradientOut) -> @location(0) vec4f {
                let radius = in.geometry.z;
                if radius <= 0.0 {
                    return in.color1; // Degenerate gradient: no extent to fade over.
                }
                let t = clamp(distance(in.localPosition, in.geometry.xy) / radius, 0.0, 1.0);
                return mix(in.color1, in.color2, t);
            }
            """
    }
#endif

/// A platform rendering backend that consumes the frame's draw commands.
@MainActor
protocol RendererBackend: AnyObject {
    func render(commands: [DrawCommand])
}

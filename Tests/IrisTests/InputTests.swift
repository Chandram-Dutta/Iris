import Testing

@testable import Iris

@Test func releaseAllKeysClearsHeldKeys() {
    let input = Input.shared
    input.keyDown(Key.left.rawValue)
    input.keyDown(Key.space.rawValue)
    #expect(input.isKeyDown(.left))
    #expect(input.isKeyDown(.space))

    input.releaseAllKeys()

    #expect(!input.isKeyDown(.left))
    #expect(!input.isKeyDown(.space))
}

/// Asset preloading for platforms where loading is asynchronous.
public enum Assets {
    /// Fetches and decodes the given assets so that the synchronous
    /// `Image.load(path)`, `Sound.load(path)`, and `Music.load(path)` APIs
    /// succeed afterwards.
    ///
    /// On the web, fetching and decoding are inherently asynchronous, so games
    /// that load assets during init (sprites, hitboxes, sounds) must preload
    /// them before creating the game. On macOS this simply warms the caches.
    @MainActor
    public static func preload(
        images: [String] = [], sounds: [String] = [], music: [String] = []
    ) async {
        #if os(WASI)
            for path in images {
                await WebImageLoader.preload(path: path)
            }
            for path in sounds {
                await WebAudioLoader.preloadSound(path: path)
            }
            for path in music {
                await WebAudioLoader.preloadMusic(path: path)
            }
        #else
            for path in images {
                _ = Image.load(path)
            }
            for path in sounds {
                _ = Sound.load(path)
            }
            for path in music {
                _ = Music.load(path)
            }
        #endif
    }
}

#if os(WASI)
    import JavaScriptKit

    /// Web Audio implementation of the Iris audio backend.
    ///
    /// Mirrors the macOS `AudioBackend`: overlapping fire-and-forget sound
    /// effects (capped at the same 16 simultaneous voices, oldest stolen
    /// first) and a single music channel with pause/resume/volume.
    ///
    /// Browsers keep an `AudioContext` suspended until a user gesture;
    /// `unlock()` is called from the input handlers, so audio starts flowing
    /// on the first keypress or click.
    @MainActor
    final class WebAudioBackend {
        static let shared = WebAudioBackend()

        private static let sfxVoiceCount = 16

        private var context: JSObject?

        private var sfxBuffers: [UInt32: JSObject] = [:]
        private var musicBuffers: [UInt32: JSObject] = [:]

        // Oldest first. Ended sources linger here until pushed out by the
        // voice cap; stopping an already-ended source is a no-op.
        private var activeSFX: [JSObject] = []

        private var musicSource: JSObject?
        private var musicGain: JSObject?
        private var musicActive = false
        private var musicPaused = false
        private var musicOffset: Double = 0
        private var musicStartTime: Double = 0
        private var currentMusic: (id: UInt32, volume: Float, loop: Bool)?

        private init() {}

        func audioContext() -> JSObject? {
            if let context {
                return context
            }
            guard let constructor = JSObject.global.AudioContext.function else {
                print("[WebAudioBackend] AudioContext is unavailable")
                return nil
            }
            let created = constructor.new()
            context = created
            return created
        }

        /// Resumes the context if the browser's autoplay policy suspended it.
        /// Must be called from a user-gesture event handler.
        func unlock() {
            guard let context, context.state.string == "suspended" else { return }
            _ = context.resume!()
        }

        func register(sfxBuffer: JSObject, for id: UInt32) {
            sfxBuffers[id] = sfxBuffer
        }

        func register(musicBuffer: JSObject, for id: UInt32) {
            musicBuffers[id] = musicBuffer
        }

        func playSound(id: UInt32, volume: Float) {
            guard let buffer = sfxBuffers[id], let context = audioContext() else { return }

            while activeSFX.count >= Self.sfxVoiceCount {
                let oldest = activeSFX.removeFirst()
                _ = oldest.stop!()
            }

            guard let source = context.createBufferSource!().object,
                let gain = context.createGain!().object
            else { return }

            source.buffer = .object(buffer)
            gain.gain.value = .number(Double(volume))
            _ = source.connect!(gain)
            _ = gain.connect!(context.destination)
            _ = source.start!()

            activeSFX.append(source)
        }

        func playMusic(id: UInt32, volume: Float, loop: Bool) {
            guard let buffer = musicBuffers[id], let context = audioContext() else { return }

            stopMusicSource()

            guard let gain = context.createGain!().object else { return }
            gain.gain.value = .number(Double(volume))
            _ = gain.connect!(context.destination)

            guard
                let source = startMusicSource(
                    buffer: buffer, gain: gain, loop: loop, offset: 0, context: context)
            else { return }

            musicSource = source
            musicGain = gain
            musicActive = true
            musicPaused = false
            musicOffset = 0
            musicStartTime = context.currentTime.number ?? 0
            currentMusic = (id, volume, loop)
        }

        func pauseMusic() {
            guard musicActive, !musicPaused, let context, musicSource != nil else { return }

            let now = context.currentTime.number ?? 0
            var elapsed = musicOffset + (now - musicStartTime)
            if let music = currentMusic, music.loop,
                let duration = musicBuffers[music.id]?.duration.number, duration > 0
            {
                elapsed = elapsed.truncatingRemainder(dividingBy: duration)
            }
            musicOffset = max(0, elapsed)

            stopMusicSource()
            musicPaused = true
        }

        func resumeMusic() {
            guard musicActive, musicPaused, let music = currentMusic,
                let buffer = musicBuffers[music.id],
                let context = audioContext(), let gain = musicGain
            else { return }

            guard
                let source = startMusicSource(
                    buffer: buffer, gain: gain, loop: music.loop, offset: musicOffset,
                    context: context)
            else { return }

            musicSource = source
            musicStartTime = context.currentTime.number ?? 0
            musicPaused = false
        }

        func stopMusic() {
            stopMusicSource()
            if let gain = musicGain {
                _ = gain.disconnect!()
                musicGain = nil
            }
            musicActive = false
            musicPaused = false
            musicOffset = 0
            currentMusic = nil
        }

        func setMusicVolume(_ volume: Float) {
            if let gain = musicGain {
                gain.gain.value = .number(Double(volume))
            }
            if let music = currentMusic {
                currentMusic = (music.id, volume, music.loop)
            }
        }

        func stopAll() {
            for source in activeSFX {
                _ = source.stop!()
            }
            activeSFX.removeAll()
            stopMusic()
        }

        private func startMusicSource(
            buffer: JSObject, gain: JSObject, loop: Bool, offset: Double, context: JSObject
        ) -> JSObject? {
            guard let source = context.createBufferSource!().object else { return nil }
            source.buffer = .object(buffer)
            source.loop = .boolean(loop)
            _ = source.connect!(gain)
            _ = source.start!(0, offset)
            return source
        }

        private func stopMusicSource() {
            if let source = musicSource {
                _ = source.stop!()
                musicSource = nil
            }
        }
    }

    /// Fetches and decodes audio files in the browser, registering the decoded
    /// buffers so the synchronous `Sound.load` / `Music.load` APIs work
    /// unchanged on the web.
    @MainActor
    enum WebAudioLoader {
        static func preloadSound(path: String) async {
            guard let buffer = await fetchAndDecode(path: path) else { return }
            let sound = AudioCache.shared.registerPreloaded(path: path)
            WebAudioBackend.shared.register(sfxBuffer: buffer, for: sound.id)
        }

        static func preloadMusic(path: String) async {
            guard let buffer = await fetchAndDecode(path: path) else { return }
            let music = MusicCache.shared.registerPreloaded(path: path)
            WebAudioBackend.shared.register(musicBuffer: buffer, for: music.id)
        }

        private static func fetchAndDecode(path: String) async -> JSObject? {
            guard let context = WebAudioBackend.shared.audioContext() else { return nil }
            do {
                let response = try await JSPromise(
                    JSObject.global.fetch!(path).object!)!.value()
                guard response.ok.boolean == true else {
                    print("[WebAudioLoader] Failed to fetch audio: \(path)")
                    return nil
                }

                let arrayBuffer = try await JSPromise(
                    response.object!.arrayBuffer!().object!)!.value()
                let decoded = try await JSPromise(
                    context.decodeAudioData!(arrayBuffer).object!)!.value()

                guard let buffer = decoded.object else {
                    print("[WebAudioLoader] Failed to decode audio: \(path)")
                    return nil
                }
                return buffer
            } catch {
                print("[WebAudioLoader] Failed to load audio \(path): \(error)")
                return nil
            }
        }
    }
#endif

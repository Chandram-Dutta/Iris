import Iris

let config = WindowConfig(
    width: 800,
    height: 600,
    title: "Space Shooter - Iris Engine",
    resizable: false
)

#if os(WASI)
    // Browser asset decoding is asynchronous, so preload everything before
    // constructing the game (Player/Enemy generate hitboxes from pixels at
    // init, and the game loads its sounds during init too).
    WebRuntime.main {
        await Assets.preload(
            images: [
                GameResources.path("spaceship.png"),
                GameResources.path("enemy.png"),
                GameResources.path("bullet.png"),
                GameResources.path("explosion.png"),
            ],
            sounds: [
                GameResources.path("shoot.wav"),
                GameResources.path("explosion.wav"),
            ],
            music: [
                GameResources.path("music.wav")
            ])
        let game = SpaceShooterGame()
        let engine = Engine()
        engine.run(game: game, config: config)
    }
#else
    let game = SpaceShooterGame()
    let engine = Engine()
    engine.run(game: game, config: config)
#endif

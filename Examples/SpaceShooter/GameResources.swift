#if os(WASI)
    enum GameResources {
        static func path(_ named: String) -> String {
            // Fetched over HTTP; root-absolute so it resolves regardless of
            // the page's own URL. Serve the repository root.
            return "/Examples/SpaceShooter/Resources/\(named)"
        }
    }
#else
    import Foundation

    enum GameResources {
        static func path(_ named: String) -> String {
            // Try Bundle.module first (SPM resources)
            if let url = Bundle.module.url(
                forResource: named, withExtension: nil, subdirectory: "Resources")
            {
                return url.path
            }
            // Try without subdirectory (flattened resources)
            if let url = Bundle.module.url(
                forResource: (named as NSString).deletingPathExtension,
                withExtension: (named as NSString).pathExtension)
            {
                return url.path
            }
            // Fallback to relative path
            return "Resources/\(named)"
        }
    }
#endif

import Foundation

/// Resolves asset URLs across both packaged `.app` bundles (`./run.sh`) and direct
/// Xcode / SwiftPM runs (`Cmd+R`), where `Bundle.main` has no copied resource bundle.
/// Also exposes the workspace `assets/pet.riv` path so live exports from Rive hot-reload.
enum AssetLocator {
    static let workspaceAssetsDirectory: URL? = {
        let fm = FileManager.default
        if let override = ProcessInfo.processInfo.environment["PIXEL_PALS_ASSETS_DIR"], !override.isEmpty {
            let url = URL(fileURLWithPath: override, isDirectory: true)
            if fm.fileExists(atPath: url.path) {
                return url
            }
        }
        let sourceFile = URL(fileURLWithPath: #filePath)
        let repoRoot = sourceFile
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let candidate = repoRoot.appendingPathComponent("assets", isDirectory: true)
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue {
            return candidate
        }
        return nil
    }()

    /// Direct path to `<repo>/assets/pet.riv` when running on the development machine.
    static var workspacePetRivURL: URL? {
        workspaceAssetsDirectory?.appendingPathComponent("\(RiveFileNames.pet).\(RiveFileNames.ext)")
    }

    /// Resolves `pet.riv`, preferring a live `<repo>/assets/pet.riv` export if present on disk.
    static func resolvePetRivURL(bundle: Bundle = .main) -> URL? {
        let fm = FileManager.default
        if let liveURL = workspacePetRivURL,
           fm.fileExists(atPath: liveURL.path),
           let attrs = try? fm.attributesOfItem(atPath: liveURL.path),
           let size = attrs[.size] as? NSNumber,
           size.intValue > 0 {
            return liveURL
        }
        return bundle.url(forResource: RiveFileNames.pet, withExtension: RiveFileNames.ext)
    }

    /// Resolves general bundle resources (`sequences.json`, `*.png`), falling back to `<repo>/assets/`
    /// when launched directly from Xcode (`Cmd+R`).
    static func url(forResource name: String, withExtension ext: String, bundle: Bundle = .main) -> URL? {
        if let bundled = bundle.url(forResource: name, withExtension: ext) {
            return bundled
        }
        if let dir = workspaceAssetsDirectory {
            let candidate = ext.isEmpty
                ? dir.appendingPathComponent(name)
                : dir.appendingPathComponent("\(name).\(ext)")
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    private enum RiveFileNames {
        static let pet = "pet"
        static let ext = "riv"
    }
}

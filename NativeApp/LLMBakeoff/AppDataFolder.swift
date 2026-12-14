import Foundation

struct AppDataFolder: Equatable, Sendable {
    static let preference = "appDataFolder"
    static let standard = URL.applicationSupportDirectory.appending(path: "LLM Bakeoff", directoryHint: .isDirectory)
    let root: URL

    init(root: URL) {
        self.root = root
    }

    init(preferences: UserDefaults = .standard) {
        let path = preferences.string(forKey: Self.preference) ?? ""
        root = path.isEmpty ? Self.standard : URL(filePath: path, directoryHint: .isDirectory)
    }

    var runs: URL { root.appending(path: "Runs", directoryHint: .isDirectory) }
    var photos: URL { root.appending(path: "My Photos", directoryHint: .isDirectory) }
    var cache: URL { root.appending(path: "Responses.store") }

    func checkAccess() throws {
        if root == Self.standard {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }
        let values = try root.resourceValues(forKeys: [.isDirectoryKey, .isWritableKey, .isReadableKey])
        guard values.isDirectory == true, values.isWritable == true, values.isReadable == true else {
            throw CatalogError.invalid("Choose a readable, writable app data folder in Settings.")
        }
    }
}

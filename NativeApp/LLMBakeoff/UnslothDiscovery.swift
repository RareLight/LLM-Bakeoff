import Foundation
import CryptoKit

private struct HubInventory: Decodable { let cached: [HubModel] }
private struct HubModel: Decodable {
    struct Capabilities: Decodable { let canChat: Bool
        enum CodingKeys: String, CodingKey { case canChat = "can_chat" }
    }
    let repoID: String
    let modelFormat: String
    let partial: Bool?
    let companion: Bool?
    let diffusers: Bool?
    let audioType: String?
    let task: String?
    let capabilities: Capabilities
    enum CodingKeys: String, CodingKey {
        case partial, companion, diffusers, task, capabilities
        case repoID = "repo_id", modelFormat = "model_format", audioType = "audio_type"
    }
}

struct UnslothDiscovery {
    let runtime: LocalRuntime
    let cacheRoot: URL

    func models() async throws -> [LocalModel] {
        let rows = try await runtime.cachedUnslothModels()
        let catalog = try await runtime.models()
        let eligible = Dictionary(rows.filter { row in
            !row.partial && !row.companion && !row.diffusers && row.audioType == nil && row.canChat
                && [nil, "", "text-generation", "text2text-generation", "image-text-to-text"].contains(row.task)
        }.map { ($0.repoID.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        var result: [String: LocalModel] = [:]
        for model in catalog {
            let pieces = model.id.split(separator: ":", maxSplits: 1).map(String.init)
            guard let repo = pieces.first, !repo.isEmpty else { continue }
            guard let row = eligible[repo.lowercased()] else { continue }
            let cache = cacheRoot.appendingPathComponent("models--" + repo.replacingOccurrences(of: "/", with: "--"))
                .appendingPathComponent("snapshots")
            var id = model.id
            let quant = pieces.count == 2 ? pieces[1] : model.quant
            var fingerprint: String?
            var visionFingerprint: String?
            var type = row.task == "image-text-to-text" ? "vlm" : model.type
            if row.modelFormat == "gguf" {
                guard let quant, let files = Self.ggufFiles(in: cache, quant: quant) else { continue }
                id = "\(repo):\(quant)"
                fingerprint = Self.fingerprintForCachedFiles(files, root: cache)
                if let snapshot = files.first?.deletingLastPathComponent() {
                    let projectors = Self.projectors(in: snapshot)
                    if !projectors.isEmpty { type = "vlm" }
                    if projectors.count == 1 {
                        visionFingerprint = Self.fingerprintForCachedFiles(files + projectors, root: cache)
                    }
                }
            } else if pieces.count > 1 || !hasCheckpoint(in: cache) { continue }
            var entry = LocalModel(id: id, quant: quant, loaded: model.loaded, type: type)
            entry.artifactFingerprint = fingerprint
            entry.visionFingerprint = visionFingerprint
            let key = id.lowercased()
            if result[key] == nil || entry.loaded == true { result[key] = entry }
        }
        return result.values.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    private func hasCheckpoint(in root: URL) -> Bool {
        guard let snapshots = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return false }
        return snapshots.contains { snapshot in
            let config = snapshot.appendingPathComponent("config.json")
            guard FileManager.default.fileExists(atPath: config.path),
                  let files = try? FileManager.default.contentsOfDirectory(at: snapshot, includingPropertiesForKeys: nil) else { return false }
            return files.contains { ["safetensors", "bin", "pt", "pth"].contains($0.pathExtension.lowercased()) && FileManager.default.fileExists(atPath: $0.path) }
        }
    }

    static func projectors(in snapshot: URL) -> [URL] {
        guard let files = FileManager.default.enumerator(at: snapshot, includingPropertiesForKeys: nil) else { return [] }
        return files.compactMap { item in
            guard let file = item as? URL, file.pathExtension.lowercased() == "gguf",
                  file.lastPathComponent.localizedCaseInsensitiveContains("mmproj"),
                  FileManager.default.fileExists(atPath: file.path) else { return nil }
            return file
        }
    }

    static func ggufFiles(in root: URL, quant: String) -> [URL]? {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return nil }
        let safeQuant = NSRegularExpression.escapedPattern(for: quant)
        guard let regex = try? NSRegularExpression(pattern: "(?:^|[-_.])(?<!UD-)" + safeQuant + "(?:-(\\d+)-of-(\\d+))?\\.gguf$", options: [.caseInsensitive]) else { return nil }
        var candidates: [[URL]] = []
        for case let file as URL in enumerator where file.pathExtension.lowercased() == "gguf" {
            let filename = file.lastPathComponent
            guard !filename.localizedCaseInsensitiveContains("mmproj") else { continue }
            guard let match = regex.firstMatch(in: filename, range: NSRange(filename.startIndex..., in: filename)),
                  FileManager.default.fileExists(atPath: file.path) else { continue }
            guard let shardRange = Range(match.range(at: 1), in: filename), let totalRange = Range(match.range(at: 2), in: filename) else {
                candidates.append([file])
                continue
            }
            let shard = String(filename[shardRange])
            let total = String(filename[totalRange])
            guard Int(shard) == 1, let totalCount = Int(total), totalCount > 0, totalCount < 10000 else { continue }
            let first = filename.replacingOccurrences(of: "-\(shard)-of-\(total).gguf", with: "")
            let files = (1...totalCount).map { number in
                let name = first + "-" + String(format: "%0*d", shard.count, number) + "-of-" + total + ".gguf"
                return file.deletingLastPathComponent().appendingPathComponent(name)
            }
            if files.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) { candidates.append(files) }
        }
        return candidates.count == 1 ? candidates[0] : nil
    }

    static func fingerprintForCachedFiles(_ files: [URL], root: URL) -> String? {
        var blobs: [String] = []
        var snapshots = Set<String>()
        for file in files {
            let prefix = root.standardizedFileURL.path + "/"
            let path = file.standardizedFileURL.path
            guard path.hasPrefix(prefix),
                  let snapshot = path.dropFirst(prefix.count).split(separator: "/").first else { return nil }
            snapshots.insert(String(snapshot))
            guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: file.path),
                  FileManager.default.fileExists(atPath: file.path) else { return nil }
            let name = URL(fileURLWithPath: target).lastPathComponent.lowercased()
            let blob = root.deletingLastPathComponent().appendingPathComponent("blobs").appendingPathComponent(name)
            let resolvedBlob = blob.resolvingSymlinksInPath().standardizedFileURL
            guard (name.count == 40 || name.count == 64), name.utf8.allSatisfy({
                (48...57).contains($0) || (97...102).contains($0)
            }), resolvedBlob == file.resolvingSymlinksInPath().standardizedFileURL,
              (try? resolvedBlob.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
            blobs.append(name)
        }
        guard snapshots.count == 1, let snapshot = snapshots.first else { return nil }
        let data = Data(([snapshot] + blobs).joined(separator: "\n").utf8)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

struct CachedHubModel: Sendable {
    let repoID: String
    let modelFormat: String
    let partial: Bool
    let companion: Bool
    let diffusers: Bool
    let audioType: String?
    let task: String?
    let canChat: Bool
}

extension LocalRuntime {
    func cachedUnslothModels() async throws -> [CachedHubModel] {
        var result: [CachedHubModel] = []
        for endpoint in ["cached-gguf", "cached-models"] {
            let (data, response) = try await self.data(path: "api/hub/\(endpoint)")
            guard let http = response as? HTTPURLResponse else { throw RuntimeError.invalidResponse }
            guard (200..<300).contains(http.statusCode) else { throw RuntimeError.http(http.statusCode) }
            let rows = try JSONDecoder().decode(HubInventory.self, from: data).cached
            result += rows.map { row in
                CachedHubModel(repoID: row.repoID, modelFormat: row.modelFormat, partial: row.partial ?? false,
                    companion: row.companion ?? false, diffusers: row.diffusers ?? false,
                    audioType: row.audioType, task: row.task, canChat: row.capabilities.canChat)
            }
        }
        return result
    }
}

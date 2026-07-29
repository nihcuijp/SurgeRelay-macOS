import Foundation

actor EngineStore {
    private var directory: URL {
        PersistenceStore.cacheDirectoryURL
            .appendingPathComponent("ScriptHubEngine", isDirectory: true)
    }

    func save(scripts: [String: Data]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, data) in scripts {
            try data.write(to: directory.appendingPathComponent(name), options: .atomic)
        }
    }

    func script(named name: String) throws -> String {
        let data = try Data(contentsOf: directory.appendingPathComponent(name))
        guard let script = String(data: data, encoding: .utf8), !script.isEmpty else {
            throw RelayError.invalidOutput("内置 Script Hub 引擎文件损坏。")
        }
        return script
    }

    func hasScript(named name: String) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path)
    }
}

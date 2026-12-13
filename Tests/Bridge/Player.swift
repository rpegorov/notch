import Foundation
import JavaScriptCore

// Run the packaged plugin script against IINA's real media engine. Only the host bindings,
// timer scheduling and the destination directory are supplied by the test.
@main struct PlaybackCheck {
    enum Failure: Error { case engine, javascript, timeout(String) }

    @MainActor static func main() async {
        do { try await exercise() }
        catch { print("IINA check failed:", error); exit(1) }
    }

    @MainActor static func exercise() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL.resolvingSymlinksInPath()
        let media = root.appending(path: "Media")
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        guard let handle = mpv_create(), let js = JSContext() else { throw Failure.engine }
        defer { mpv_terminate_destroy(handle) }
        for (name, value) in [("vo","null"), ("ao","null"), ("ao-null-buffer","0.05"), ("config","no"), ("load-scripts","no"), ("terminal","no")] {
            guard mpv_set_option_string(handle, name, value) >= 0 else { throw Failure.engine }
        }
        guard mpv_initialize(handle) >= 0 else { throw Failure.engine }

        func command(_ name: String, _ args: [String]) -> Int32 {
            let strings = ([name] + args).map { strdup($0) }
            defer { strings.forEach { free($0) } }
            var argv: [UnsafePointer<CChar>?] = strings.map { UnsafePointer($0) } + [nil]
            return mpv_command(handle, &argv)
        }
        func prop(_ key: String) -> String {
            guard let ptr = mpv_get_property_string(handle, key) else { return "" }
            defer { mpv_free(ptr) }
            return String(cString: ptr)
        }

        guard command("loadfile", [root.appending(path: CommandLine.arguments[2]).path]) >= 0 else { throw Failure.engine }
        let get: @convention(block) (String) -> String = { prop($0) }
        let set: @convention(block) (String, Bool) -> Void = { key, value in
            precondition(key == "pause" && mpv_set_property_string(handle,key,value ? "yes" : "no") >= 0)
        }
        let run: @convention(block) (String, [String]) -> Void = { name, args in
            precondition(name == "seek" && args == ["17", "absolute+exact"])
            precondition(command(name,args) >= 0)
        }
        func scoped(_ path: String) -> URL {
            let file = URL(fileURLWithPath: path).standardizedFileURL
            precondition(file.deletingLastPathComponent().resolvingSymlinksInPath().path == media.path)
            return file
        }
        let write: @convention(block) (String, String) -> Void = { path, content in
            try! Data(content.utf8).write(to: scoped(path), options: .atomic)
        }
        let read: @convention(block) (String) -> String = { try! String(contentsOf: scoped($0), encoding: .utf8) }
        let exists: @convention(block) (String) -> Bool = { FileManager.default.fileExists(atPath: scoped($0).path) }
        let api: [String: Any] = ["get": get, "set": set, "command": run, "write": write, "read": read,
                                  "exists": exists, "directory": media.path]
        js.setObject(api, forKeyedSubscript: "api" as NSString)
        js.evaluateScript("""
        var tick;
        function setInterval(callback) { tick = callback; }
        var iina = {
          console:{ error: message => { throw Error(message); } },
          file: { read: api.read, write: api.write, exists: api.exists },
          utils: { resolvePath: path => api.directory },
          mpv: { getString: api.get, getNumber: key => Number(api.get(key)), getFlag: key => api.get(key)==='yes',
            set: api.set, command: api.command }
        };
        """)
        js.evaluateScript(try String(contentsOf: root.appending(path: "main.js"), encoding: .utf8))
        guard js.exception == nil else { throw Failure.javascript }

        let store = ExternalPlayerStore()
        let bridge = MediaBridge(store: store)
        bridge.connect(folders: [media])
        defer { bridge.stop() }
        func wait(_ label: String, _ matches: (ExternalPlayer) -> Bool) async throws -> ExternalPlayer {
            for _ in 0..<12 {
                js.evaluateScript("tick()")
                if let exception = js.exception {
                    print(exception.toString() ?? "JS exception")
                    throw Failure.javascript
                }
                try await Task.sleep(for: .milliseconds(650))
                if let player = store.players.first(where: matches) { print(label, "OK"); return player }
            }
            print("Position", prop("time-pos"), "paused", prop("pause"), "observed", store.players.first?.position ?? -1)
            throw Failure.timeout(label)
        }
        let player = try await wait("playback") { $0.source == "IINA" && $0.isPlaying && $0.duration > 30 }
        store.send(player.id, .pause)
        _ = try await wait("pause") { !$0.isPlaying && prop("pause") == "yes" }
        store.send(player.id, .seek(17))
        _ = try await wait("seek") { abs($0.position - 17) < 0.1 && abs((Double(prop("time-pos")) ?? 0) - 17) < 0.1 }
        store.send(player.id, .play)
        _ = try await wait("resume") { $0.isPlaying && $0.position > 17 && prop("pause") == "no" }
    }
}

import Darwin
import Foundation
import KeyServer
import os

let usage = """
nines-server set-key                       asks for the Claude key, checks it and keeps it in the keychain
nines-server forget-key                    removes it
nines-server run --login L --host H        serves the app on 127.0.0.1, for one Tailscale sign-in and this Mac's Tailscale name
                 [--port 8377]
Tools/server.sh sets all of this up.
"""

func stop(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func option(_ name: String) -> String? {
    let a = CommandLine.arguments
    guard let i = a.firstIndex(of: "--" + name), i + 1 < a.count else { return nil }
    return a[i + 1]
}

/// Doesn't show what's typed, and never takes the key as an argument, which other programs could see.
func askForKey() -> String {
    var buffer = [CChar](repeating: 0, count: 512)
    guard readpassphrase("Claude key: ", &buffer, buffer.count, RPP_REQUIRE_TTY) != nil else { stop("Run this in Terminal, so you can type the key.") }
    return String(cString: buffer).trimmingCharacters(in: .whitespacesAndNewlines)
}

func check(_ key: String) async -> String? {
    var r = URLRequest(url: URL(string: "https://api.anthropic.com/v1/models")!)
    r.setValue(key, forHTTPHeaderField: "x-api-key")
    r.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
    do {
        let (_, response) = try await URLSession(configuration: .ephemeral).data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return status == 200 ? nil : status == 401 ? "That key didn't work. Check you copied all of it." : "Anthropic answered with an error (\(status)). The key wasn't saved."
    } catch { return "Couldn't reach Anthropic to check the key. It wasn't saved." }
}

switch CommandLine.arguments.dropFirst().first {
case "set-key":
    let key = askForKey()
    if key.isEmpty { stop("No key given.") }
    if let problem = await check(key) { stop(problem) }
    let status = KeyStore.save(key)
    guard status == errSecSuccess else { stop("The keychain didn't take the key (\(status)).") }
    print("The key works and is in this Mac's keychain.")

case "forget-key":
    let status = KeyStore.remove()
    guard status == errSecSuccess || status == errSecItemNotFound else { stop("The keychain didn't remove the key (\(status)).") }
    print("The key is gone from this Mac.")

case "run":
    guard let login = option("login"), let host = option("host") else { stop(usage) }
    guard let port = UInt16(option("port") ?? "8377"), port > 0 else { stop("That isn't a port.") }
    let logger = Logger(subsystem: "com.maruthgoyal.nines-server", category: "requests")
    let key = KeyCache { KeyStore.read() }
    let server = KeyServer(access: Access(logins: [login], host: host), key: { key.get() }) { logger.notice("\($0, privacy: .public)") }
    do {
        let http = try HTTPServer(port: port) { server.handle($0, $1) }
        let port = try await http.start { stop("Stopped listening: \($0)") }
        logger.notice("listening on 127.0.0.1:\(port, privacy: .public)")
        while true { try await Task.sleep(for: .seconds(86400)) }
    } catch { stop("Couldn't listen on port \(port): \(error)") }

default:
    stop(usage)
}

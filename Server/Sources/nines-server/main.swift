import Darwin
import Foundation
import KeyServer
import os

let usage = """
nines-server set-key [--keep]              asks for the Claude key, checks it and keeps it. With --keep, only if there's none yet
nines-server set-push FILE.p8 --team T     keeps Apple's push key, after checking it with Apple
nines-server set-tokens --host H           sets up short-lived Claude tokens, with steps for the Claude Console
nines-server rehearse                      what the coach would text right now. Sends nothing
nines-server test-push                     sends a test text to the phone
nines-server status                        what's set up
nines-server forget                        removes everything it keeps
nines-server run --login L --host H        serves the app on 127.0.0.1, for one Tailscale sign-in and this Mac's Tailscale name
                 [--port 8377]
Tools/server.sh does all of this for you.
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
func askFor(_ what: String) -> String {
    print(what + ": ", terminator: "")
    fflush(stdout)
    return (readLine() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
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

let vault: Vault
do { vault = try Vault(folder: option("folder").map { URL(filePath: $0) } ?? .applicationSupportDirectory.appending(path: "Nines Server/Kept")) } catch { stop("Couldn't open what the server keeps: \(error)") }

func saved<T: Decodable>(_ n: Vault.Name, _ type: T.Type) -> T? {
    do { return try vault.read(n).map { try Watch.decoder.decode(T.self, from: $0) } } catch { stop("Couldn't read \(n.rawValue): \(error)") }
}
func claudeKey() -> String? { (try? vault.read(.claudeKey)).flatMap { $0 }.map { String(decoding: $0, as: UTF8.self) } }

/// Everything put together. The log never has what's said, only that something happened.
func assemble(_ access: Access, _ log: @escaping @Sendable (String) -> Void) -> (KeyServer, Watch) {
    let key = KeyCache { claudeKey() }
    let passes = saved(.tokens, Passes.Setup.self).map { Passes($0, signer: vault.signer) }
    let push: Push?
    do { push = try saved(.push, Push.Setup.self).map { try Push($0) } } catch { stop("The push key doesn't work: \(error)") }
    let server = KeyServer(access: access, key: { key.get() }, passes: passes, log: log)
    let watch = Watch(load: { try vault.read(.book) }, save: { d in if let d { try vault.save(d, .book) } else { vault.remove(.book) } }, claude: server, push: push, log: log)
    server.watch = watch
    return (server, watch)
}

switch CommandLine.arguments.dropFirst().first {
case "set-key":
    if CommandLine.arguments.contains("--keep") {
        if claudeKey() != nil || vault.has(.tokens) { exit(0) }
        // From the first version. macOS asks once whether this may read it.
        if let old = KeyStore.read() {
            do { try vault.save(Data(old.utf8), .claudeKey) } catch { stop("Couldn't keep the key: \(error)") }
            KeyStore.remove()
            print("Moved the Claude key out of the keychain, so updates won't ask for it again.")
            exit(0)
        }
    }
    let key = askForKey()
    if key.isEmpty { stop("No key given.") }
    if let problem = await check(key) { stop(problem) }
    do { try vault.save(Data(key.utf8), .claudeKey) } catch { stop("Couldn't keep the key: \(error)") }
    KeyStore.remove()
    print("The key works. It's kept encrypted, and only this Mac can open it.")

case "set-push":
    guard let file = CommandLine.arguments.dropFirst(2).first, !file.hasPrefix("--") else { stop(usage) }
    let url = URL(filePath: (file as NSString).expandingTildeInPath), name = url.deletingPathExtension().lastPathComponent
    guard name.hasPrefix("AuthKey_"), let id = name.split(separator: "_").last.map({ String($0.prefix(10)) }), id.count == 10 else { stop("Keep the file's name as Apple made it, AuthKey_ and the key's ID.") }
    guard let key = try? String(contentsOf: url, encoding: .utf8) else { stop("Couldn't read \(file).") }
    let team = option("team") ?? askFor("Apple team ID, 10 characters")
    let setup = Push.Setup(key: key, keyID: id, team: team)
    do {
        if let problem = await (try Push(setup)).check(topic: option("topic") ?? "com.maruthgoyal.coach") { stop(problem) }
        try vault.save(Watch.encoder.encode(setup), .push)
    } catch { stop("That isn't a push key: \(error)") }
    print("Apple accepts the key. It's kept encrypted now, so you can delete \(url.lastPathComponent).")

case "set-tokens":
    guard let host = option("host") else { stop(usage) }
    let issuer = "https://\(host)"
    let jwk = try JSONSerialization.data(withJSONObject: Passes.publicKey(vault.signer), options: [.sortedKeys, .withoutEscapingSlashes])
    print("""
    In the Claude Console, open https://platform.claude.com/keys/workload-identity, choose Connect workload, then Custom OIDC, and enter:

      Issuer URL         \(issuer)
      Keys               inline, with this one key (it's public, not a secret):
                         \(String(decoding: jwk, as: UTF8.self))
      Longest JWT life   43200 seconds
      Subject            \(Passes.subject)
      Audience           \(Passes.audience)
      Scope              workspace:inference
      Token lifetime     86400 seconds
      Workspace          the one with your spend limit

    It then shows a rule ID. The organization ID is at https://platform.claude.com/settings/organization

    """)
    let rule = option("rule") ?? askFor("Rule ID (fdrl_…)"), organization = option("organization") ?? askFor("Organization ID")
    var problem = ""
    for seconds in [43200.0, 3600] {
        let setup = Passes.Setup(rule: rule, organization: organization, issuer: issuer, noteSeconds: seconds)
        do {
            let p = try await Passes(setup, signer: vault.signer).fresh()
            try vault.save(Watch.encoder.encode(setup), .tokens)
            let hours = p.expires.timeIntervalSinceNow / 3600
            print("It works. Tokens last \(hours < 1.5 ? "about an hour" : "\(Int(hours.rounded())) hours"). The Claude key isn't needed any more: you can delete it in the Console and run set-key only if you go back.")
            vault.remove(.claudeKey)
            exit(0)
        } catch let e as Passes.Refused { problem = "Anthropic said no (\(e.status)). https://platform.claude.com/keys/workload-identity?tab=history says why." } catch { problem = "Couldn't reach Anthropic: \(error)" }
    }
    stop(problem)

case "rehearse", "test-push":
    let (_, watch) = assemble(Access(logins: [], host: "")) { print($0) }
    do { print(CommandLine.arguments[1] == "rehearse" ? try await watch.rehearse() : await watch.sendTest()) } catch { stop("Couldn't ask Claude: \(error)") }

case "status":
    print("Claude: " + (vault.has(.tokens) ? "short-lived tokens" : vault.has(.claudeKey) ? "a key" : "not set up"))
    print("Texting first: " + (vault.has(.push) ? (vault.has(.book) ? "set up, and the phone has been in touch" : "set up, waiting for the phone") : "not set up. Run Tools/server.sh set-push"))

case "forget":
    KeyStore.remove()
    do { try FileManager.default.removeItem(at: vault.folder) } catch { stop("Couldn't remove everything: \(error)") }
    print("Nothing is left of what the server kept.")

case "run":
    guard let login = option("login"), let host = option("host") else { stop(usage) }
    guard let port = UInt16(option("port") ?? "8377"), port > 0 else { stop("That isn't a port.") }
    let logger = Logger(subsystem: "com.maruthgoyal.nines-server", category: "requests")
    let (server, watch) = assemble(Access(logins: [login], host: host)) { logger.notice("\($0, privacy: .public)") }
    // A Mac that's asleep can't answer or text. The screen still turns off.
    let awake = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .suddenTerminationDisabled], reason: "Answering the coach app")
    do {
        let http = try HTTPServer(port: port) { server.handle($0, $1) }
        let port = try await http.start { stop("Stopped listening: \($0)") }
        logger.notice("listening on 127.0.0.1:\(port, privacy: .public)")
        while true {
            await watch.tick()
            try await Task.sleep(for: .seconds(30))
        }
    } catch { stop("Couldn't listen on port \(port): \(error)") }
    _ = awake

default:
    stop(usage)
}

import SwiftUI

/// Goes straight to Claude the way the app does, with a real pass, and says which models answer.
/// A simulator can't prove that it's a real device, so this is a Mac app, opened by Tools/direct.sh.
@main
struct Direct: App {
    init() {
        Task.detached {
            let isFine = await Self.check()
            print(isFine ? "Every model answered." : "The direct way to Claude doesn't work.")
            fflush(stdout)
            exit(isFine ? 0 : 1)
        }
    }

    var body: some Scene { WindowGroup { EmptyView() } }

    static func check() async -> Bool {
        let pass: String
        do { pass = try await ClaudePass.shared.token() } catch {
            print("No pass: \(error)")
            return false
        }
        print("Apple and Anthropic gave this Mac a pass.")
        if CommandLine.arguments.contains("chat") { return await chat(pass) }
        var isFine = true
        for model in CommandLine.arguments.dropFirst() where model.hasPrefix("claude-") {
            do {
                let (body, answer) = try await ask(["model": .string(model), "max_tokens": 200, "messages": [["role": "user", "content": "Say hi."]]], pass)
                print("\(model): \(answer.statusCode)")
                for h in ["request-id", "anthropic-workspace-id", "anthropic-organization-id"] { print("  \(h): \(answer.value(forHTTPHeaderField: h) ?? "none")") }
                if answer.statusCode != 200 {
                    isFine = false
                    print("  " + why(body))
                }
            } catch {
                isFine = false
                print("\(model): \(error.localizedDescription)")
            }
        }
        return isFine
    }

    /// What the app really sends, written by one of its tests and read from standard input: the whole prompt, every tool, and an answer to what
    /// Claude did with them, so that its thinking goes back too. Says how each went, not what was said.
    private static func chat(_ pass: String) async -> Bool {
        guard let model = CommandLine.arguments.last(where: { $0.hasPrefix("claude-") }), let all = try? JSON(parsing: FileHandle.standardInput.readDataToEndOfFile()).array, !all.isEmpty else {
            print("There's nothing to send.")
            return false
        }
        for (n, one) in all.enumerated() {
            var request = one
            request["model"] = .string(model); request["stream"] = .bool(false); request["metadata"] = ["user_id": "check"]
            for round in 1...3 {
                do {
                    let (body, answer) = try await ask(request, pass)
                    guard answer.statusCode == 200, let reply = try? JSON(parsing: body), let content = reply["content"]?.array else {
                        print("Request \(n + 1), round \(round): \(answer.statusCode) \(answer.value(forHTTPHeaderField: "request-id") ?? "")\n  \(why(body))")
                        return false
                    }
                    let calls = content.filter { $0["type"]?.string == "tool_use" }, stop = reply["stop_reason"]?.string ?? "", u = reply["usage"]
                    print("Request \(n + 1), round \(round): 200, \(reply["model"]?.string ?? ""), \(stop), tools: \(calls.compactMap { $0["name"]?.string }), "
                        + ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens", "output_tokens"].map { "\($0) \(u?[$0]?.int ?? 0)" }.joined(separator: ", "))
                    guard ["tool_use", "end_turn"].contains(stop) else { return false }
                    // Only a conversation has tools. The others are one question each.
                    guard one["tools"] != nil, round < 3 else { break }
                    let next: JSON = calls.isEmpty ? [["type": "text", "text": "Three days a week at home, with two dumbbells. My left knee hurts sometimes."]]
                        : .array(calls.map { ["type": "tool_result", "tool_use_id": $0["id"] ?? "", "content": "ok"] })
                    request["messages"] = .array((request["messages"]?.array ?? []) + [["role": "assistant", "content": .array(content)], ["role": "user", "content": next]])
                    if let c = reply["container"]?["id"] { request["container"] = c }
                } catch {
                    print("Request \(n + 1), round \(round): \(error.localizedDescription)")
                    return false
                }
            }
        }
        return true
    }

    private static func ask(_ body: JSON, _ pass: String) async throws -> (Data, HTTPURLResponse) {
        var r = URLRequest(url: ClaudePass.home.appending(path: "v1/messages"))
        r.httpMethod = "POST"; r.timeoutInterval = 600; r.httpBody = body.data
        for (name, value) in ["content-type": "application/json", "authorization": "Bearer \(pass)", "anthropic-version": env("VERSION"), "anthropic-beta": env("BETAS")] {
            r.setValue(value, forHTTPHeaderField: name)
        }
        let (data, answer) = try await URLSession.shared.data(for: r)
        guard let answer = answer as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, answer)
    }

    private static func why(_ body: Data) -> String { (try? JSON(parsing: body))?["error"]?["message"]?.string ?? "It didn't say why." }

    private static func env(_ name: String) -> String { ProcessInfo.processInfo.environment[name] ?? "" }
}

/// Stands in for the app's. Only the key's name is kept, which is no use without this Mac, so Apple isn't asked for a new key each time.
enum Keychain {
    enum Item: String { case claude }

    static func read<T: Decodable>(_ i: Item, as: T.Type) -> T? {
        guard let key = UserDefaults.standard.string(forKey: "key") else { return nil }
        return ClaudePass.Saved(key: key, token: "", ends: .distantPast) as? T
    }

    static func write<T: Encodable>(_ i: Item, _ value: T?) { UserDefaults.standard.set((value as? ClaudePass.Saved)?.key, forKey: "key") }
}

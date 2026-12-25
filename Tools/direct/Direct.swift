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
        var isFine = true
        for model in CommandLine.arguments.dropFirst() where model.hasPrefix("claude-") {
            var r = URLRequest(url: ClaudePass.home.appending(path: "v1/messages"))
            r.httpMethod = "POST"; r.timeoutInterval = 120
            r.httpBody = JSON.obj(["model": .string(model), "max_tokens": 200, "messages": [["role": "user", "content": "Say hi."]]]).data
            for (name, value) in ["content-type": "application/json", "authorization": "Bearer \(pass)", "anthropic-version": env("VERSION"), "anthropic-beta": env("BETAS")] {
                r.setValue(value, forHTTPHeaderField: name)
            }
            do {
                let (body, answer) = try await URLSession.shared.data(for: r)
                guard let answer = answer as? HTTPURLResponse else { return false }
                print("\(model): \(answer.statusCode)")
                for h in ["request-id", "anthropic-workspace-id", "anthropic-organization-id"] { print("  \(h): \(answer.value(forHTTPHeaderField: h) ?? "none")") }
                if answer.statusCode != 200 {
                    isFine = false
                    print("  " + ((try? JSON(parsing: body))?["error"]?["message"]?.string ?? "It didn't say why."))
                }
            } catch {
                isFine = false
                print("\(model): \(error.localizedDescription)")
            }
        }
        return isFine
    }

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

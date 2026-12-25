import Foundation

/// A scripted stand-in for Claude, so the app can be explored without an account. It sends
/// the same kind of replies through the same agent loop and tools, and never pretends
/// to have understood something it hasn't.
struct DemoModel: ModelClient {
    var pace = 1.0

    func send(_ request: JSON, onUpdate: @escaping @Sendable (StreamUpdate) -> Void) async throws -> ModelReply {
        let messages = request["messages"]?.array ?? []
        onUpdate(.thinking)
        try await Task.sleep(for: .seconds(0.7 * pace))
        let r = reply(to: messages)
        for t in r.tools { onUpdate(.tool(name: t.0)) }
        var shown = ""
        for word in r.text.split(separator: " ", omittingEmptySubsequences: false) {
            shown += (shown.isEmpty ? "" : " ") + word
            onUpdate(.text(shown))
            try await Task.sleep(for: .seconds(0.022 * pace))
        }
        return ModelReply(content: blocks(r), stopReason: r.tools.isEmpty ? "end_turn" : "tool_use")
    }

    func content(for messages: [JSON]) -> [JSON] { blocks(reply(to: messages)) }
    private func blocks(_ r: Reply) -> [JSON] {
        (r.text.isEmpty ? [] : [["type": "text", "text": .string(r.text)]])
            + r.tools.map { ["type": "tool_use", "id": .string("demo_\(newID())"), "name": .string($0.0), "input": $0.1] }
    }

    private struct Reply { var text = ""; var tools: [(String, JSON)] = [] }

    private func isResult(_ m: JSON) -> Bool { m["content"]?.array?.contains { $0["type"]?.string == "tool_result" } ?? false }
    private func texts(_ m: JSON) -> [String] { m["content"]?.array?.compactMap { $0["text"]?.string } ?? [] }

    private func reply(to messages: [JSON]) -> Reply {
        guard let last = messages.last else { return Reply(text: "Hey.") }
        let turns = messages.filter { $0["role"]?.string == "user" && !isResult($0) }
        let snapshot = turns.last.map(texts)?.first { $0.hasPrefix("<app_snapshot>") } ?? ""
        let said = turns.last.map(texts)?.last ?? ""

        if isResult(last) {
            let tools = messages.dropLast().last?["content"]?.array?.compactMap { $0["type"]?.string == "tool_use" ? $0["name"]?.string : nil } ?? []
            if last["content"]?.array?.contains(where: { $0["is_error"]?.bool == true }) == true {
                if tools.contains("suggest_meals") { return Reply(text: "I only have one sample week, and something you avoid is in it, so I won't suggest it\n\nwith your real coach, plans go around that") }
                return Reply(text: "Hm, that didn't go through. Nothing changed.")
            }
            return Reply(text: followUp(tools))
        }
        if snapshot.contains("Onboarded: no") {
            let answers = turns.filter { !(texts($0).last ?? "").hasPrefix("<app_event>") }.count
            return interview(answers, said: said)
        }
        if said.hasPrefix("<app_event>") { return event(said) }
        return chat(said.lowercased(), last: turns.last!, live: live(snapshot), snapshot: snapshot, messages: messages)
    }

    private func live(_ snapshot: String) -> JSON? {
        snapshot.split(separator: "\n").first { $0.hasPrefix("LIVE WORKOUT: ") }.flatMap { try? JSON(parsing: String($0.dropFirst(14))) }
    }

    private func ask(_ q: String, _ options: [JSON], multiple: Bool = false) -> (String, JSON) {
        ("ask", ["question": .string(q), "options": .array(options), "multiple": .bool(multiple)])
    }

    private func interview(_ n: Int, said: String) -> Reply {
        switch n {
        case 0: Reply(text: "Hey, I'm your coach 👋\n\nQuick chat, then I'll build you something you'll actually stick to.", tools: [ask("So what are we going after?", ["Get stronger", "Lose some fat", "Feel better day to day", "Train for something"], multiple: true)])
        case 1: Reply(text: "Love that.", tools: [("update_profile", ["goals": [["title": .string(said)]]]), ask("On a normal week, not a perfect one, how many days can you really train?", ["2 days", "3 days", "4 days", "5 or more"])])
        case 2: Reply(text: "Honest number. That's the one we'll build on.", tools: [ask("What have you got to work with?", ["Full gym", "Dumbbells at home", "Just me and a floor"])])
        case 3: Reply(tools: [("remember", ["add": [.string("Trains with: \(said)")]]), ask("Anything I should work around?", ["Nope, all good", "Cranky shoulder", "Bad knee", "Lower back"], multiple: true)])
        case 4: Reply(tools: [("remember", ["add": [.string("Work around: \(said)")]]), ask("Last one. When you've fallen off before, what did it?", ["Work got busy", "Plan was too much", "Got bored", "One bad day turned into ten"], multiple: true)])
        default: Reply(text: "Got it. That's exactly what we'll plan for.", tools: [("remember", ["add": [.string("Has fallen off because: \(said)")]]), ("set_plan", DemoData.plan), ("finish_onboarding", [:])])
        }
    }

    private func followUp(_ tools: [String]) -> String {
        if tools.contains("finish_onboarding") { return "Here's your plan. Small on purpose." }
        if tools.contains("suggest_meals") { return "cook once today, eat all week\n\nfriday dinner's yours" }
        if tools.contains("ask") || tools.contains("log_promise") { return "" }
        if tools.contains("edit_workout") { return "Sorted. Same muscles, no drama.\n\nIf it still bugs you, stop and tell me." }
        if tools.contains("log_food") { return "Demo mode can't work out real food, so that's a made-up sample entry. Your real coach estimates it from your photo or description." }
        if tools.contains("show_card") { return "Drag to spin it round, pinch to zoom." }
        if tools.contains("log_misses") { return "ok, noted. happens\n\nnothing to make up for" }
        return "Done."
    }

    private func event(_ e: String) -> Reply {
        func after(_ lead: String) -> String? {
            e.range(of: lead).map { e[$0.upperBound...].prefix { $0 != "." } }.map { String($0).trimmingCharacters(in: .whitespaces) }
        }
        if let out = after("Can't on:") ?? after("logged as missed:") {
            let cooked = e.contains(HonestDay.label), one = !out.contains(",")
            let first = cooked ? "ok, day's closed" : one ? "\(out.prefix(1).lowercased() + out.dropFirst()), out for today. noted, happens" : "noted. happens"
            guard let open = after("Still open today:") else { return Reply(text: first + "\n\ntomorrow's a new block") }
            return Reply(text: first + "\n\nstill open: \(open.lowercased())")
        }
        if after("took a miss back on:") != nil { return Reply(text: "nice, back on") }
        if e.contains("just finished") { return Reply(text: "That's another one in the bank 🔥\n\nShowing up is the whole game.") }
        return Reply(text: "[quiet]")
    }

    private static var week: [(String, JSON)] { [("suggest_meals", DemoMeals.week(from: Day.today.adding(1))), ("set_prep", DemoMeals.prep(on: .today))] }
    /// What they said they can't or won't eat. Only plain food names, and all but the hated ones count as an allergy.
    private static func foods(in t: String) -> [JSON] {
        let known = ["shellfish", "peanut", "nuts", "dairy", "milk", "gluten", "wheat", "egg", "fish", "soy", "sesame", "pork", "chicken", "beans", "mushroom", "cilantro", "onion", "tomato", "salmon"]
        return t.split(whereSeparator: { ".,;".contains($0) }).flatMap { part in
            let hates = ["hate", "don't like", "can't stand", "not a fan"].contains { part.contains($0) }, words = part.split { !$0.isLetter }
            return known.filter { k in words.contains { $0.hasPrefix(k) } }.map { JSON.obj(["name": .string($0), "allergy": .bool(!hates)]) }
        }
    }

    private func chat(_ t: String, last: JSON, live: JSON?, snapshot: String, messages: [JSON]) -> Reply {
        func has(_ words: String...) -> Bool { words.contains { t.contains($0) } }
        // Food for the week. It asks about allergies once, before anything else.
        let asked = snapshot.contains("Foods to avoid: "), before = messages.dropLast().last { $0["role"]?.string == "assistant" }.map(texts)?.last ?? ""
        if before.contains("any allergies"), !asked { return Reply(tools: [("set_foods_to_avoid", ["foods": .array(Self.foods(in: t))])] + Self.week) }
        if has("plan my meals", "meal plan", "sort my food", "food this week", "meal prep", "groceries for") {
            return asked ? Reply(tools: Self.week) : Reply(text: "yep. any allergies, or stuff you hate?")
        }
        let hasPhoto = last["content"]?.array?.contains { $0["type"]?.string == "image" } ?? false
        if t.contains("<form_check") || has("form check") { return Reply(text: "I'm the demo coach, so I can't watch video. The angles on the form check screen were measured on your phone and are real.\n\nSign in and your real coach looks at the frames and gives you a cue.") }
        if has("day off", "i'm sick", "feeling sick"), let due = snapshot.split(separator: "\n").first(where: { $0.hasPrefix("Due today: ") }) {
            let ids = due.split(separator: "[").dropFirst().compactMap { $0.split(separator: "]").first.map(String.init) }
            return Reply(text: "Day off it is. Nothing today counts against you.\n\nWe pick it up tomorrow.", tools: ids.map { ("log_promise", ["promise_id": .string($0), "status": "excused"]) })
        }
        if hasPhoto || has("i ate", "i had", "for lunch", "for breakfast", "for dinner", "log food") {
            return Reply(tools: [("log_food", ["title": "Sample meal (demo)", "detail": "Made-up numbers. Demo mode can't see or estimate food.", "nutrients": ["kcal": 620, "protein_g": 42, "carbs_g": 58, "fat_g": 22], "estimated": true])])
        }
        if has("fucked up", "messed up", "blew it", "bad day", "rough day", "went badly") { return Reply(tools: [("log_misses", ["all": true])]) }   // only what they might type
        if let live, let blocks = live["blocks"]?.array {
            let exercises = blocks.flatMap { $0["exercises"]?.array ?? [] }
            func open(_ e: JSON) -> [JSON] { (e["sets"]?.array ?? []).filter { $0["status"]?.string == "pending" } }
            if has("hurt", "cranky", "shoulder", "knee", "swap", "instead", "different", "pain"),
               let e = exercises.first(where: { x in open(x).contains { $0["id"] == live["current_set_id"] } }) {
                let new: JSON = ["name": "Glute bridge", "movement": "glute-bridge", "cue": "Pause and squeeze at the top", "sets": [["count": .num(open(e).count), "reps": 12, "rest": 60]]]
                return Reply(text: "Say no more.", tools: [("edit_workout", ["target": "live", "summary": .string("Swapped \(e["name"]?.string?.lowercased() ?? "that") for glute bridges"), "edits": [["op": "replace_exercise", "exercise_id": e["id"] ?? .null, "exercise": new]]])])
            }
            if has("short on time", "minutes", "quick", "hurry", "shorter"), let block = blocks.last(where: { $0["role"]?.string == "main" }), let e = block["exercises"]?.array?.last, !open(e).isEmpty {
                return Reply(text: "No stress, shorter still counts.", tools: [("edit_workout", ["target": "live", "summary": .string("Cut \(e["name"]?.string?.lowercased() ?? "the last exercise") to save time"), "edits": [["op": "remove_exercise", "exercise_id": e["id"] ?? .null]]])])
            }
        }
        if let m = MovementLibrary.all.first(where: { m in t.contains(m.name.lowercased()) || m.aliases.contains { t.contains($0.lowercased()) } }) {
            return Reply(tools: [("show_card", ["card": "movement", "movement": .string(m.id)])])
        }
        return Reply(text: "I'm the demo coach, so I'm working from a small script.\n\nTry \"show me a deadlift\", or start a workout and tell me your shoulder hurts or you're short on time.\n\nFor the real thing, leave the demo in Settings and sign in.")
    }
}

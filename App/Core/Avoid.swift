import Foundation

/// Something they can't or won't eat, looked for here as well as by the coach.
/// It only knows names. It can say a food has nuts, or that a label is worth reading, never that something is fine.
struct Avoid: Codable, Equatable, Identifiable {
    var name: String
    var allergy: Bool?
    var id: String { name.lowercased() }
    var isAllergy: Bool { allergy == true }

    func isIn(_ food: String) -> Bool { Finder(self).refuses(food) != nil }

    // MARK: Words

    /// Lowercase, one of each: "Eggs" is "egg" and "Berries" is "berry".
    static func words(_ s: String) -> [String] {
        s.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "en")).split { !$0.isLetter && !$0.isNumber }.map { w in
            let w = String(w)
            if w.count > 4, w.hasSuffix("ies") { return w == "anchovies" ? "anchovy" : w == "brownies" ? "brownie" : w == "cookies" ? "cookie" : w == "smoothies" ? "smoothie" : w.dropLast(3) + "y" }
            if w.count > 4, ["oes", "shes", "ches", "sses", "xes"].contains(where: w.hasSuffix) { return w == "quiches" ? "quiche" : String(w.dropLast(2)) }
            return w.count > 3 && w.hasSuffix("s") && !w.hasSuffix("ss") && !["couscous", "hummus", "houmous", "asparagus", "octopus", "molasses"].contains(w) ? String(w.dropLast()) : w
        }
    }
    fileprivate static func at(_ w: [String], _ part: [String]) -> Int? { part.isEmpty || w.count < part.count ? nil : (0...(w.count - part.count)).first { Array(w[$0..<($0 + part.count)]) == part } }
    fileprivate static func has(_ w: [String], _ part: [String]) -> Bool { at(w, part) != nil }

    private static let fluff: Set = ["allergy", "allergic", "allergie", "intolerance", "intolerant", "sensitivity", "sensitive", "disease", "severe", "severely", "mild", "mildly", "bad", "to", "free", "no", "all", "any", "product", "food", "anything", "with", "containing", "kind", "type", "of", "my", "a", "the", "very", "trace"]

    /// "nuts and eggs" is two foods. Each is checked on its own, whatever was typed or saved.
    static func split(_ all: [Avoid]) -> [Avoid] {
        var out: [Avoid] = []
        for a in all {
            var s = a.name
            // "Nuts except almonds" is still nuts. The exception is for them to decide, not for a word match.
            if let r = s.range(of: #"\b(except|but not|other than|apart from)\b"#, options: [.regularExpression, .caseInsensitive]) { s = String(s[..<r.lowerBound]) }
            let whole = [["half", "and", "half"], ["mac", "and", "cheese"], ["macaroni", "and", "cheese"]].contains(words(s))
            let parts = whole ? [s] : s.replacingOccurrences(of: #"[,;:/&+()\n.]|\b(and|or|plus|also|as well as|especially|including|like|such as)\b"#, with: "|", options: [.regularExpression, .caseInsensitive]).split(separator: "|").map(String.init)
            for p in parts {
                var w = p.split(whereSeparator: \.isWhitespace).map(String.init)
                func isFluff(_ x: String) -> Bool { words(x).allSatisfy(fluff.contains) }
                let bare = w.contains { isFluff($0) }
                while w.count > 1, isFluff(w.first!) { w.removeFirst() }
                while w.count > 1, isFluff(w.last!) { w.removeLast() }
                var name = w.joined(separator: " ")
                guard !words(name).isEmpty, !(parts.count > 1 && isFluff(name)) else { continue }
                if bare, ["nut", "tree nut", "peanut", "egg"].contains(name.lowercased()) { name += "s" }
                if let i = out.firstIndex(where: { words($0.name) == words(name) }) { if a.isAllergy { out[i].allergy = true } } else { out.append(.init(name: name, allergy: a.allergy)) }
            }
        }
        return out
    }

    /// Named after a meat without being a piece of it. A chicken sausage is still raw chicken.
    static func isMadeFrom(_ s: String) -> Bool {
        let w = words(s)
        return ["sauce", "paste", "stock", "broth", "cube", "bouillon", "seasoning", "gravy", "soup"].contains { has(w, [$0]) }
    }
    private static let sealed = ["sauce", "paste", "stock", "broth", "cube", "bouillon", "dressing", "marinade", "seasoning", "mix", "sausage", "burger", "pesto", "gravy", "curry", "soup", "ready meal"].map(words)
    private static let plainAnyway = ["tomato paste", "soy sauce", "apple sauce", "burger bun", "curry powder", "curry leaf", "ice cube"].map(words)
    /// Its own ingredients are on a label nobody here has read, whatever the allergy.
    static func isReadyMade(_ s: String) -> Bool { let w = words(s); return sealed.contains { has(w, $0) } && !plainAnyway.contains { has(w, $0) } }

    // MARK: What foods are

    /// Terms are kept as words, so "Soy sauce" is found in "2 tbsp dark soy sauce" and "ham" isn't found in "graham".
    private struct Kind {
        /// What people call it when they say they avoid it. These are also the food.
        let names: [[String]]
        /// The same food by other names.
        let also: [[String]]
        /// Nearly always made with it. Refused for an allergy.
        let has: [[String]]
        /// Often made with it. Worth reading the label for.
        let label: [[String]]
        /// Words that could mean any of the kinds in this one: "mixed nuts" for someone who can't have almonds.
        let vague: [[String]]
        let kinds: [String]
        /// A vegan one isn't it, but may have been made next to it.
        let animal: Bool
        /// Names that hold a word without holding the food.
        let not: [[String]]
        init(_ names: String, also: String = "", has: String = "", label: String = "", vague: String = "", kinds: [String] = [], animal: Bool = false, not: String = "") {
            func t(_ s: String) -> [[String]] { s.split(separator: ",").map { Avoid.words(String($0)) }.filter { !$0.isEmpty } }
            self.names = t(names); self.also = t(also); self.has = t(has); self.label = t(label); self.vague = t(vague); self.kinds = kinds; self.animal = animal; self.not = t(not)
        }
    }

    private static let nutty = "nut butter, granola, muesli, chocolate, trail mix, cereal, energy bar, protein bar, snack bar, cookie, biscuit, brownie, cake, pastry, ice cream, praline, nougat, dukkah, baklava, biscotti, vegan cheese, mole, gianduja, turron, hot chocolate, cocoa, muffin, pastry, bread"
    private static let table: [String: Kind] = [
        // Someone who says "nuts" may well mean peanuts too. "Tree nuts" leaves them out.
        "nut": Kind("nut", vague: "nut," + nutty, kinds: ["treenut", "peanut"], not: "water chestnut, tiger nut"),
        "treenut": Kind("tree nut, treenut", also: "nut", has: "praline, nougat, dukkah, baklava, gianduja, turron, marzipan, trail mix", label: nutty + ", peanut", vague: "nut," + nutty, kinds: ["almond", "cashew", "walnut", "pecan", "pistachio", "hazelnut", "macadamia", "brazilnut", "pinenut", "chestnut"], not: "water chestnut, tiger nut"),
        "almond": Kind("almond", has: "marzipan, frangipane, amaretto, amaretti, orgeat, macaron, romesco, financier, bakewell"),
        "cashew": Kind("cashew"), "walnut": Kind("walnut"), "pecan": Kind("pecan"), "macadamia": Kind("macadamia"), "brazilnut": Kind("brazil nut"),
        "pistachio": Kind("pistachio", label: "mortadella"), "hazelnut": Kind("hazelnut, filbert, cobnut", has: "nutella, gianduja, dukkah, frangelico"),
        "pinenut": Kind("pine nut, pignoli", has: "pesto"), "chestnut": Kind("chestnut", also: "marron", not: "water chestnut"),
        "peanut": Kind("peanut, groundnut, monkey nut", also: "satay, pb2", has: "pad thai, gado gado", label: nutty + ", chili crisp, chilli crisp, chili oil, chilli oil, curry sauce, egg roll, spring roll"),

        "dairy": Kind("dairy, milk, lactose, casein, whey", also: "buttermilk, custard, gelato", has: "caesar, ranch, alfredo, bechamel, white sauce, tiramisu, cheesecake, dulce de leche, fudge, toffee, butterscotch, brioche, croissant, cake, pancake, waffle, crepe, milkshake, latte, cappuccino, ganache, milk chocolate, white chocolate, danish, scone",
                      label: "chocolate, bread, breadcrumb, sourdough, baguette, bun, bagel, naan, granola, muesli, cereal, margarine, spread, caramel, protein powder, protein bar, energy bar, snack bar, cookie, biscuit, brownie, muffin, cupcake, pastry, cracker, ham, deli meat, hot dog, meatball, mashed potato, creamer, sorbet, sherbet, marshmallow, vegan cheese, hot chocolate, breaded, oat milk", kinds: ["cheese", "butter", "cream", "yogurt"], animal: true,
                      not: "coconut milk, almond milk, oat milk, soy milk, soya milk, rice milk, cashew milk, hemp milk, pea milk, macadamia milk, hazelnut milk, coconut cream, oat cream, soy cream, cream of coconut, cream of rice, cream of wheat, coconut yogurt, soy yogurt, almond yogurt, oat yogurt, peanut butter, almond butter, cashew butter, nut butter, seed butter, sunflower butter, hazelnut butter, walnut butter, pistachio butter, pecan butter, apple butter, cocoa butter, butter bean, butter lettuce, butternut, cream of tartar, cream cracker, rice cake, fish cake, crab cake, potato cake, oat cake"),
        "cheese": Kind("cheese", also: "parmesan, mozzarella, cheddar, feta, ricotta, halloumi, paneer, gouda, brie, mascarpone, burrata, camembert, gruyere, provolone, pecorino, manchego, stilton, gorgonzola, roquefort, emmental, edam, havarti, monterey jack, pepper jack, colby, cotija, queso, asiago, grana padano, comte, fontina, taleggio, raclette, quark, velveeta, philadelphia", has: "caesar, pesto, alfredo, carbonara, cheesecake, tiramisu, pizza, lasagna, lasagne, quesadilla, macaroni cheese, fondue, tzatziki", label: "ravioli, tortellini, risotto, gnocchi, meatball"),
        "butter": Kind("butter", also: "ghee, beurre", has: "croissant, brioche, shortbread, hollandaise, toffee, butterscotch, bechamel, danish, puff pastry", label: "pastry, cookie, biscuit, cake, bread, spread, margarine, naan, caramel, popcorn"),
        "cream": Kind("cream, creme", also: "creme fraiche, half and half, ice cream, whipped topping", has: "alfredo, ganache, tiramisu, panna cotta", label: "soup, curry, caramel"),
        "yogurt": Kind("yogurt, yoghurt", also: "skyr, labneh, kefir", has: "tzatziki, raita, lassi", label: "naan, tikka, marinade, tandoori"),

        "gluten": Kind("gluten, coeliac, celiac", label: "oat, granola, muesli, tamari, miso, gochujang, oyster sauce, worcestershire, rice cracker, tortilla chip, taco shell, soba, surimi, crab stick, imitation crab, hot dog, meatball, chocolate, fries, energy bar, protein bar, snack bar, protein powder, corn bread, cornbread, deli meat, vegan meat, veggie burger, licorice, curry powder, blue cheese", vague: "", kinds: ["wheat", "barley", "rye"], not: ""),
        "wheat": Kind("wheat", also: "flour, bread, breadcrumb, pasta, spaghetti, noodle, couscous, bulgur, farro, spelt, semolina, durum, kamut, freekeh, einkorn, emmer, triticale, seitan, panko, pita, bagel, cracker, baguette, bun, roll, naan, sourdough, ciabatta, focaccia, tortilla, orzo, macaroni, penne, lasagne, lasagna, ramen, udon, croissant, crouton, filo, phyllo, pastry, pizza, gnocchi, matzo, fettuccine, tagliatelle, linguine, rigatoni, fusilli, farfalle, vermicelli, ravioli, tortellini, wonton, gyoza, on toast, soy sauce, teriyaki", has: "hoisin, ponzu, tempura, brioche, cake, cupcake, muffin, brownie, cookie, biscuit, scone, pancake, waffle, crepe, doughnut, donut, pie crust, pretzel, baklava, dumpling, breaded, roux, bechamel, cereal, danish, tiramisu, cheesecake, shortbread", label: "beer, oat, granola, muesli, tamari, miso, gravy, meatball, rice cracker, tortilla chip, soba, surimi, cornbread, corn bread, chocolate",
                      not: "corn tortilla, rice noodle, glass noodle, shirataki noodle, kelp noodle, zucchini noodle, courgette noodle, mung bean noodle, sweet potato noodle, rice vermicelli, almond flour, rice flour, coconut flour, corn flour, cornflour, chickpea flour, buckwheat flour, tapioca flour, potato flour, oat flour, cassava flour, quinoa flour, teff flour, millet flour, sorghum flour, gram flour, chickpea pasta, lentil pasta, rice pasta, corn pasta, quinoa pasta, bean pasta, pea pasta, rice cake, potato cake, corn cake, tortilla chip, corn chip, rice cracker, rice paper roll, corn bread"),
        "barley": Kind("barley", also: "malt, beer, ale, lager, stout, barley malt", label: "cereal, worcestershire, miso, chocolate, soup", not: "root beer, ginger beer, ginger ale"), "rye": Kind("rye", also: "pumpernickel, triticale", label: "bread, cracker, crispbread"),
        "oat": Kind("oat, oatmeal, porridge", has: "granola, flapjack, overnight oat, muesli", label: "cereal, energy bar, snack bar, cookie, bread, crumble"),

        "egg": Kind("egg", also: "frittata, omelette, omelet, meringue, quiche, scotch egg", has: "mayonnaise, mayo, aioli, hollandaise, bearnaise, caesar, tartar sauce, remoulade, custard, carbonara, brioche, cake, cupcake, muffin, brownie, pancake, waffle, crepe, french toast, macaron, tiramisu, egg noodle, pavlova, eggnog, challah, sponge finger",
                    label: "bread, sourdough, bun, bagel, naan, pasta, noodle, ramen, lasagne, lasagna, ravioli, tortellini, gnocchi, pastry, croissant, danish, doughnut, donut, cookie, biscuit, ranch, coleslaw, slaw, ice cream, marshmallow, nougat, meatball, breaded, tempura, batter, fish cake, crab cake, surimi, crab stick, imitation crab, protein powder, protein bar, veggie burger, english muffin, dumpling, wonton, pretzel, scone, cheesecake", animal: true,
                    not: "eggplant, egg plant, flax egg, chia egg, rice cake, fish cake, crab cake, potato cake, oat cake, corn cake, english muffin, rice noodle"),

        "seafood": Kind("seafood", vague: "seafood", kinds: ["shellfish", "fish"], animal: true),
        "shellfish": Kind("shellfish", also: "seafood", has: "xo sauce, seafood stock, bouillabaisse, cioppino", label: shelly, vague: "shellfish, seafood," + shelly, kinds: ["crustacean", "mollusc"], animal: true),
        "crustacean": Kind("crustacean", also: "krill", vague: "crustacean", kinds: ["shrimp", "crab", "lobster", "crayfish"], animal: true),
        "shrimp": Kind("shrimp, prawn", also: "scampi, gamba, ebi, belacan, langoustine", has: "xo sauce", label: "dim sum, spring roll, pad thai, dumpling"), "crab": Kind("crab", not: "crab apple, imitation crab", ), "lobster": Kind("lobster", also: "langoustine, scampi", label: "bisque"), "crayfish": Kind("crayfish, crawfish"),
        "mollusc": Kind("mollusc, mollusk", also: "snail, escargot, cockle, whelk, abalone, conch", vague: "mollusc", kinds: ["clam", "mussel", "oyster", "scallop", "squid", "octopus"], animal: true),
        "clam": Kind("clam", also: "vongole", has: "clamato, chowder"), "mussel": Kind("mussel"), "oyster": Kind("oyster", not: "oyster mushroom", ), "scallop": Kind("scallop"), "squid": Kind("squid, calamari, calamar"), "octopus": Kind("octopus"),
        "fish": Kind("fish", also: "seafood, haddock, tilapia, sardine, pilchard, mackerel, halibut, bass, herring, pollock, snapper, grouper, catfish, swordfish, monkfish, sole, flounder, perch, hake, mahi, barramundi, turbot, eel, unagi, caviar, roe, tobiko, kipper, branzino, bream, plaice, whitebait, sprat, whiting, coley, pangasius, basa, arctic char", has: "surimi, crab stick, imitation crab, dashi, bonito, katsuobushi, nam pla, nuoc cham, bouillabaisse, cioppino, taramasalata", label: fishy, vague: "fish, seafood, surimi, dashi, bouillabaisse," + fishy, kinds: ["salmon", "tuna", "cod", "trout", "anchovy"], animal: true),
        "salmon": Kind("salmon", also: "lox, gravlax"), "tuna": Kind("tuna", also: "ahi, albacore, bonito, skipjack"), "cod": Kind("cod", also: "scrod, bacalao, bacalhau"), "trout": Kind("trout"), "anchovy": Kind("anchovy", has: "worcestershire, caesar, puttanesca, bagna cauda, fish sauce"),

        "soy": Kind("soy, soya, soybean, soyabean", also: "tofu, tempeh, edamame, miso, tamari, natto, yuba", has: "teriyaki, hoisin, gochujang, doenjang, ponzu, tvp, textured vegetable protein, black bean sauce, sukiyaki, bulgogi, soy lecithin", label: "chocolate, bread, breadcrumb, bun, margarine, spread, mayonnaise, mayo, oyster sauce, worcestershire, protein powder, protein bar, energy bar, snack bar, granola, cereal, veggie burger, vegan, plant based, kimchi, ramen, cookie, biscuit, cracker, hot dog, meatball, vegetable oil, canned tuna, chili crisp, chilli crisp, fish sauce"),
        "sesame": Kind("sesame", also: "tahini, benne", has: "hummus, houmous, halva, halvah, zaatar, za'atar, gomasio, dukkah, baba ganoush, everything bagel, furikake, tahina", label: "bun, bagel, bread, breadcrumb, cracker, breadstick, pretzel, falafel, granola, hoisin, teriyaki, gochujang, ramen, bulgogi, kimchi, sushi, energy bar, snack bar, protein bar, chili crisp, chilli crisp, spice blend"),
        "mustard": Kind("mustard", also: "dijon", has: "piccalilli", label: "vinaigrette, mayonnaise, mayo, curry powder, pickle, coleslaw, ketchup, deli meat, ham, hot dog"), "celery": Kind("celery, celeriac", has: "mirepoix, soffritto, waldorf", label: "bolognese, ragu, stuffing, tomato juice, spice blend"),
        "lupin": Kind("lupin, lupine, lupini", label: "gluten free, bread, pasta, pastry, flour, protein bar"), "sulphite": Kind("sulphite, sulfite, sulfur dioxide, sulphur dioxide", has: "wine", label: "dried fruit, dried apricot, raisin, sultana, dried mango, vinegar, cider, beer, pickle, lemon juice, lime juice, shrimp, prawn, molasses, sauerkraut, frozen potato, jam", not: ""),
        "corn": Kind("corn, maize", also: "sweetcorn, polenta, masa, hominy, popcorn, grits, cornmeal, cornstarch, cornflour, cornbread, tortilla chip", label: "tortilla, taco shell, baking powder, syrup, cereal, custard powder, powdered sugar, icing sugar, breaded, nacho"),
        "coconut": Kind("coconut", also: "copra, desiccated coconut", label: "granola, chocolate, curry sauce, vegan cheese, vegan butter, creamer, energy bar, snack bar"),
        "garlic": Kind("garlic", has: "aioli, pesto, hummus, houmous, tzatziki, kimchi, toum, chimichurri", label: "salsa, spice blend, ketchup, guacamole"), "onion": Kind("onion", also: "shallot, scallion, spring onion, leek, chive", label: "salsa, kimchi, spice blend, ketchup, guacamole, meatball, relish"),
        "tomato": Kind("tomato", also: "passata, pomodoro", has: "ketchup, salsa, marinara, bolognese, arrabbiata, puttanesca, pico de gallo", label: "baked bean, pizza, chili, enchilada, tikka"),

        "meat": Kind("meat", also: "sausage, mince, deli meat, rabbit, hot dog, pate", label: "refried bean, gelatin, gelatine", vague: "meat, mince, sausage", kinds: ["redmeat", "poultry"], animal: true, not: "goat cheese, goat milk, goat yogurt, beef tomato, lamb's lettuce, coconut meat, crab meat"),
        "redmeat": Kind("red meat, alpha gal, mammal", also: "venison, bison, goat, veal", has: "gelatin, gelatine, marshmallow", label: "mince, deli meat, hot dog, meatball, gummy", kinds: ["beef", "pork", "lamb"], animal: true),
        "beef": Kind("beef", also: "steak, veal, brisket, sirloin, ribeye, pastrami, bresaola, oxtail, beef mince", label: "mince, meatball, hot dog, gelatin, gelatine, bolognese", not: "beef tomato, tuna steak, salmon steak, cauliflower steak, pork steak, swordfish steak"), "lamb": Kind("lamb, mutton", label: "mince, kofta, gyro, doner", not: "lamb's lettuce"),
        "pork": Kind("pork", also: "bacon, ham, prosciutto, pancetta, chorizo, salami, lard, gelatin, gelatine, pepperoni, guanciale, mortadella, gammon, speck, nduja, bratwurst, soppressata", has: "carbonara, marshmallow", label: "mince, meatball, hot dog, deli meat, refried bean, gummy, dumpling, ramen", not: "turkey bacon, beef bacon, vegetable gelatin"),
        "poultry": Kind("poultry", also: "goose, quail, duck", vague: "poultry", kinds: ["chicken", "turkey"], animal: true), "chicken": Kind("chicken", label: "deli meat, meatball, hot dog, nugget"), "turkey": Kind("turkey", label: "deli meat, meatball, hot dog"),
    ]
    private static let shelly = "kimchi, curry paste, fish sauce, fish stock, paella, bisque, gumbo, jambalaya, laksa, tom yum, prawn cracker, surimi, crab stick, imitation crab, dim sum, sushi"
    private static let fishy = "kimchi, curry paste, worcestershire, caesar, tapenade, furikake, ramen, miso soup, paella, sushi, omega 3, gelatin, gelatine, laksa, tom yum, green goddess, barbecue sauce, bbq sauce"
    private static let parents: [String: [String]] = table.reduce(into: [:]) { out, e in for k in e.value.kinds { out[k, default: []].append(e.key) } }

    // MARK: Looking

    /// One food to avoid, with everything it goes by.
    struct Finder {
        let avoid: Avoid
        /// Only the word itself can be looked for.
        let onlyWord: Bool
        private let refuse: [[String]], plain: [[String]], label: [[String]], not: [[String]], free: [[String]], animal: Bool

        init(_ a: Avoid) {
            avoid = a
            var mine = Avoid.words(a.name).filter { !Avoid.fluff.contains($0) }
            if mine.isEmpty { mine = Avoid.words(a.name) }
            func up(_ k: String) -> Set<String> { (Avoid.parents[k] ?? []).reduce(into: []) { $0.insert($1); $0.formUnion(up($1)) } }
            func down(_ k: String) -> Set<String> { (Avoid.table[k]?.kinds ?? []).reduce(into: [k]) { $0.formUnion(down($1)) } }
            // "King prawns" is prawns. "Red meat" isn't all meat, so the longest name wins. A dislike means just what it says.
            var named: [(kind: String, name: [String])] = []
            for (k, v) in Avoid.table {
                let said = Self.without(mine, up(k).union([k]).flatMap { Avoid.table[$0]!.not })
                for n in v.names where a.isAllergy ? Avoid.has(said, n) : said == n { named.append((k, n)) }
            }
            let kinds = Set(named.filter { n in !named.contains { $0.name.count > n.name.count && Avoid.has($0.name, n.name) } }.map(\.kind))
            let inside = kinds.reduce(into: Set<String>()) { $0.formUnion(down($1)) }, above = kinds.reduce(into: Set<String>()) { $0.formUnion(up($1)) }.subtracting(inside)
            func all(_ ks: Set<String>, _ get: (Kind) -> [[String]]) -> [[String]] { ks.sorted().flatMap { get(Avoid.table[$0]!) } }
            plain = [mine] + all(inside, \.names)
            refuse = plain + all(inside, \.also) + (a.isAllergy ? all(inside, \.has) : [])
            label = a.isAllergy ? all(inside, \.label) + all(inside, \.vague) + all(above, \.vague) : []
            not = all(inside.union(above), \.not)
            // "Lactose-free" helps with lactose, not with a milk allergy.
            free = ([mine] + all(kinds.union(above), \.names).filter { !["lactose", "whey", "casein"].contains($0.joined()) }).map { $0 + ["free"] }
            animal = inside.union(above).contains { Avoid.table[$0]!.animal }
            onlyWord = a.isAllergy && kinds.isEmpty
        }

        private static func without(_ w: [String], _ parts: [[String]]) -> [String] {
            var w = w
            for p in parts.sorted(by: { $0.count > $1.count }) { while let i = Avoid.at(w, p) { w.replaceSubrange(i..<(i + p.count), with: ["-"]) } }
            return w
        }
        private struct Clause { var words: [String]; var isFree = false; var isVegan = false }
        /// "Dairy-free spread, then cheese" is two things, and only the first is free of anything.
        private func clauses(_ s: String) -> [Clause] {
            var out: [Clause] = []
            for part in s.split(whereSeparator: { ",;:.()&+/\n".contains($0) }) {
                let w = Avoid.words(String(part))
                var now: [String] = []
                for (i, x) in w.enumerated() {
                    let half = i > 0 && i + 1 < w.count && w[i - 1] == "half" && w[i + 1] == "half"
                    if !half, ["and", "with", "then", "or", "plus"].contains(x) { out.append(.init(words: now)); now = [] } else { now.append(x) }
                }
                out.append(.init(words: now))
            }
            out.removeAll { $0.words.isEmpty }
            for i in out.indices {
                let f = free.first { Avoid.has(out[i].words, $0) }, v = animal && (Avoid.has(out[i].words, ["vegan"]) || Avoid.has(out[i].words, ["plant", "based"]))
                guard f != nil || v else { continue }
                // "Oats, gluten-free": it's said of the one before. "Cheddar and dairy-free spread": it isn't.
                let said = ["free", "vegan", "plant", "based", "certified", "labelled", "labeled", "type", "kind", "if", "needed", "one", "brand", "variety"] + (f ?? [])
                let alone = out[i].words.allSatisfy(said.contains)
                for j in alone && out.count > 1 ? [i, i > 0 ? i - 1 : 1] : [i] { if f != nil { out[j].isFree = true } else { out[j].isVegan = true } }
            }
            return out
        }
        /// "Roll them up" isn't a bread roll.
        private static func isVerb(_ t: [String], _ w: [String]) -> Bool {
            if t == ["spread"] { return true }
            guard t.count == 1, let i = w.firstIndex(of: t[0]), i + 1 < w.count else { return false }
            switch t[0] {
            case "roll": return ["the", "it", "them", "up", "out", "into", "each", "around", "tightly", "over", "to"].contains(w[i + 1])
            case "bread": return ["the", "it", "them", "each"].contains(w[i + 1])
            case "mince": return ["the", "it", "them"].contains(w[i + 1])
            case "fish": return w[i + 1] == "out"
            default: return false
            }
        }

        /// The word in it that gives it away.
        func refuses(_ food: String) -> String? { hit(food, refuse, besides: [], step: false) }
        /// In a sentence, where "the milk" is whichever milk the ingredients say.
        func refuses(step: String, besides ingredients: [String]) -> String? { hit(step, refuse, besides: ingredients, step: true) }
        /// A dish is named after what's in it. "Cauliflower pizza" has no crust to speak of.
        func refuses(title: String, besides ingredients: [String]) -> String? { hit(title, plain, besides: ingredients, step: true) }

        private func hit(_ s: String, _ terms: [[String]], besides: [String], step: Bool) -> String? {
            let known = besides.map(Avoid.words)
            for c in clauses(s) where !c.isFree && !c.isVegan {
                let w = Self.without(c.words, not)
                if let t = terms.first(where: { t in Avoid.has(w, t) && !(step && Self.isVerb(t, w)) && !known.contains { Avoid.has($0, t) } }) { return t.joined(separator: " ") }
            }
            return nil
        }
        /// Often made with it, or impossible to tell. Only for an allergy, and only when it isn't refused.
        func needsLabel(_ food: String) -> Bool {
            guard avoid.isAllergy, refuses(food) == nil else { return false }
            return clauses(food).contains { c in !c.isFree && (Avoid.isReadyMade(c.words.joined(separator: " ")) || label.contains { Avoid.has(c.words, $0) } || (c.isVegan && refuse.contains { Avoid.has(Self.without(c.words, not), $0) })) }
        }
        func labels(step: String, besides ingredients: [String]) -> [String] {
            guard avoid.isAllergy, refuses(step: step, besides: ingredients) == nil else { return [] }
            let known = ingredients.map(Avoid.words)
            var out: [String] = []
            for c in clauses(step) where !c.isFree {
                if let t = label.filter({ t in Avoid.has(c.words, t) && !Self.isVerb(t, c.words) && !known.contains { Avoid.has($0, t) } }).max(by: { $0.count < $1.count }) { out.append(t.joined(separator: " ")) }
            }
            return out
        }
    }
}

// MARK: - A plan, checked

/// What a plan has in it that they avoid, and what only a label can say.
struct FoodCheck: Equatable {
    struct Hit: Equatable {
        enum Place: Equatable { case ingredient, title, step(Int), prep(String), meal(String) }
        /// nil for a meal without a recipe, and for prep that belongs to none.
        var recipe: String?
        var place: Place
        /// "Cheddar", or the sentence that says it.
        var what: String
        var avoid: Avoid
    }
    struct Label: Equatable, Identifiable {
        /// The same as in the grocery list.
        var id: String
        var food: String
        var avoids: [String]
        var recipes: [String]
        var note: String { "Check the label for \(FoodCheck.list(avoids))" }
    }
    var hits: [Hit] = []
    var labels: [Label] = []
    /// Meals without a recipe, such as eating out.
    var asks: [String] = []
    /// Allergies that are only looked for by name.
    var onlyWords: [String] = []
    private var allergies: [String] = []

    static func list(_ s: [String]) -> String { s.map { $0.lowercased() }.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))) }

    init(_ p: MealPlan, _ avoids: [Avoid]) {
        let finders = Avoid.split(avoids).map(Avoid.Finder.init)
        onlyWords = finders.filter(\.onlyWord).map(\.avoid.name)
        allergies = finders.filter(\.avoid.isAllergy).map(\.avoid.name)
        func label(_ food: String, _ a: Avoid, _ recipe: String?) {
            let id = Groceries.key(food)
            if let i = labels.firstIndex(where: { $0.id == id }) {
                if !labels[i].avoids.contains(a.name) { labels[i].avoids.append(a.name) }
                if let recipe, !labels[i].recipes.contains(recipe) { labels[i].recipes.append(recipe) }
            } else { labels.append(.init(id: id, food: food.prefix(1).uppercased() + food.dropFirst(), avoids: [a.name], recipes: [recipe].compactMap { $0 })) }
        }
        for f in finders {
            for r in p.recipes {
                let names = r.ingredients.map(\.name), found = names.filter { f.refuses($0) != nil }
                hits += found.map { .init(recipe: r.id, place: .ingredient, what: $0, avoid: f.avoid) }
                for n in names where f.needsLabel(n) { label(n, f.avoid, r.id) }
                if found.isEmpty {
                    if (names.isEmpty ? f.refuses(r.title) : f.refuses(title: r.title, besides: names)) != nil { hits.append(.init(recipe: r.id, place: .title, what: r.title, avoid: f.avoid)) }
                    for (i, s) in r.steps.enumerated() where f.refuses(step: s, besides: names) != nil { hits.append(.init(recipe: r.id, place: .step(i + 1), what: s, avoid: f.avoid)) }
                }
                for s in r.steps { for l in f.labels(step: s, besides: names) { label(l, f.avoid, r.id) } }
            }
            // One recipe cooked from its own page has the recipe's own steps.
            for s in p.prep where s.single == nil && s.finishedAt == nil {
                for t in s.steps {
                    if let r = t.recipeID, hits.contains(where: { $0.recipe == r && $0.avoid == f.avoid }) { continue }
                    let names = (p.recipe(t.recipeID).map { [$0] } ?? p.recipes).flatMap(\.ingredients).filter { t.recipeID != nil || f.refuses($0.name) == nil }.map(\.name)
                    for line in [t.title] + t.lines + [t.check].compactMap({ $0 }) {
                        if f.refuses(step: line, besides: names) != nil { hits.append(.init(recipe: t.recipeID, place: .prep(s.title), what: line, avoid: f.avoid)); break }
                        for l in f.labels(step: line, besides: names) { label(l, f.avoid, t.recipeID) }
                    }
                }
            }
            for m in p.meals where m.recipeID == nil && m.state != .open {
                let t = m.title ?? ""
                if f.refuses(t) != nil { hits.append(.init(place: .meal(m.id), what: t, avoid: f.avoid)) } else if f.avoid.isAllergy, m.isWaiting, !t.isEmpty, !asks.contains(t) { asks.append(t) }
            }
        }
        asks.removeAll { a in hits.contains { $0.what == a } }
        // Refused for one allergy is refused. It doesn't also need its label read.
        labels.removeAll { l in hits.contains { $0.place == .ingredient && Groceries.key($0.what) == l.id } }
    }

    func recipe(_ id: String?) -> [Hit] { id == nil ? [] : hits.filter { $0.recipe == id } }
    func meal(_ m: PlannedMeal) -> [Hit] { m.recipeID != nil ? recipe(m.recipeID) : hits.filter { $0.place == .meal(m.id) } }
    func labels(in recipe: String) -> [Label] { labels.filter { $0.recipes.contains(recipe) } }
    func label(_ food: String) -> Label? { let k = Groceries.key(food); return labels.first { $0.id == k } }

    // MARK: Said to the person

    /// "Check 2 labels for nuts"
    static func count(_ l: [Label]) -> String? { l.isEmpty ? nil : "Check \(l.count) label\(l.count == 1 ? "" : "s") for \(list(l.reduce(into: []) { a, x in for n in x.avoids where !a.contains(n) { a.append(n) } }))" }
    var onlyWordNote: String? { onlyWords.isEmpty ? nil : "Only checked for the word\(onlyWords.count == 1 ? "" : "s") \(Self.list(onlyWords)). Read the labels." }
    var askNote: String? { asks.isEmpty ? nil : "Ask about \(Self.list(allergies)): \(asks.joined(separator: ", ").lowercased())" }
    /// "Has cheddar. You avoid dairy."
    static func warning(_ h: [Hit]) -> String? {
        guard !h.isEmpty else { return nil }
        let foods = h.filter { $0.place == .ingredient }.map(\.what).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }, names = h.map(\.avoid.name).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return "\(foods.isEmpty ? "Mentions" : "Has") \(list(foods.isEmpty ? names : foods)). You avoid \(list(names))."
    }
    /// Everything there is to say about the whole plan.
    var notes: [String] { [Self.warning(hits), Self.count(labels), askNote, onlyWordNote].compactMap { $0 } }

    // MARK: Said to the coach

    func problems(in p: MealPlan) -> [String] {
        hits.map { h in
            let r = p.recipe(h.recipe)?.title ?? "", why = "they avoid \(h.avoid.name)\(h.avoid.isAllergy ? " because of an allergy" : "")."
            switch h.place {
            case .ingredient: return "\(r) has \(h.what), and \(why)"
            case .title: return "\(r) sounds like it has \(h.avoid.name), and \(why)"
            case .step(let n): return "Step \(n) of \(r) says \"\(h.what)\", and \(why)"
            case .prep(let s): return "\(s) says \"\(h.what)\", and \(why)"
            case .meal(let id): return "\(h.what) on \(p.meals.first { $0.id == id }?.day.key ?? "that day") sounds like it has \(h.avoid.name), and \(why)"
            }
        }
    }
}

extension FoodCheck {
    /// Something they can't have was already in the plan, from before they said so. It stays until they deal with it, but no more of it gets planned.
    func planned(in p: MealPlan, since old: MealPlan) -> [String] {
        let had = Set(old.meals.filter(\.isWaiting).map { [$0.id, $0.recipeID ?? ""] })
        return p.meals.filter { $0.isWaiting && !recipe($0.recipeID).isEmpty && !had.contains([$0.id, $0.recipeID ?? ""]) }.compactMap { m in Self.warning(recipe(m.recipeID)).map { "\(p.title(m)) can't go on \(m.day.key). \($0)" } }
    }
    /// Meals still to come that they can't have, frozen ones too.
    func waiting(in p: MealPlan) -> [PlannedMeal] { p.meals.filter { $0.isWaiting && !meal($0).isEmpty } }
    /// "3 meals have dairy in them. One is in the freezer."
    func summary(in p: MealPlan) -> String? {
        let m = waiting(in: p), cold = m.filter { $0.cookedOn != nil && $0.isFrozen }.count
        guard !m.isEmpty else { return nil }
        let names = m.flatMap(meal).map(\.avoid.name).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return "\(m.count) meal\(m.count == 1 ? " has" : "s have") \(Self.list(names)) in \(m.count == 1 ? "it" : "them").\(cold == 0 ? "" : " \(cold == 1 ? "One is" : "\(cold) are") in the freezer.")"
    }
}

extension MealPlan {
    func checked(_ avoid: [Avoid]) -> FoodCheck { FoodCheck(self, avoid) }
}

import Foundation

/// A small English language model: ~47,000 words with how often each is used.
/// It powers the invisible key targets, inline predictions and autocorrect.
final class WordModel {
    static let shared = WordModel()

    private var words: [String] = []      // sorted, lowercase
    private var counts: [Double] = []
    /// Brands, products, names and slang that are never corrected (protected.txt)
    private(set) var protectedLower: Set<String> = []
    /// Brand spellings with capitals inside (iphone → iPhone), applied as a case-only fix
    private(set) var properCase: [String: String] = [:]
    private var brandKeys: [String] = []  // sorted lowercase keys of properCase, for completions
    private(set) var ready = false
    private let lock = NSLock()

    private init() {}

    func loadInBackground() {
        DispatchQueue.global(qos: .userInitiated).async { self.load() }
    }

    private func load() {
        lock.lock(); defer { lock.unlock() }
        guard !ready, let url = Bundle.main.url(forResource: "words", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        var pairs: [(String, Double)] = []
        pairs.reserveCapacity(48_000)
        for line in text.split(separator: "\n") {
            guard let sp = line.lastIndex(of: " "), let c = Double(line[line.index(after: sp)...]) else { continue }
            pairs.append((String(line[..<sp]), c))
        }
        pairs.sort { $0.0 < $1.0 }
        words = pairs.map(\.0)
        counts = pairs.map(\.1)
        if let purl = Bundle.main.url(forResource: "protected", withExtension: "txt"),
           let ptext = try? String(contentsOf: purl, encoding: .utf8) {
            for raw in ptext.split(separator: "\n") {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.isEmpty || line.hasPrefix("#") { continue }
                if line.hasPrefix("~") { protectedLower.insert(String(line.dropFirst()).lowercased()); continue }
                let low = line.lowercased()
                protectedLower.insert(low)
                // Only spellings with a capital after the first letter get fixed: iPhone, eBay, YouTube, McDonald's
                if line.dropFirst().contains(where: { $0.isUppercase }) || (line.first?.isLowercase ?? false && line.contains(where: { $0.isUppercase })) {
                    properCase[low] = line
                }
            }
            brandKeys = properCase.keys.sorted()
        }
        ready = true
    }

    // MARK: Lookup

    private func lowerBound(_ s: String) -> Int {
        var lo = 0, hi = words.count
        while lo < hi { let m = (lo + hi) / 2; if words[m] < s { lo = m + 1 } else { hi = m } }
        return lo
    }

    /// Indices of all words starting with `p`
    private func range(prefix p: String) -> Range<Int> {
        let a = lowerBound(p)
        var b = a
        while b < words.count && words[b].hasPrefix(p) { b += 1 }
        return a..<b
    }

    func count(_ w: String) -> Double {
        guard ready else { return 0 }
        let i = lowerBound(w)
        return i < words.count && words[i] == w ? counts[i] : 0
    }

    func contains(_ w: String) -> Bool { count(w) > 0 }

    // MARK: Next letter, for the invisible key targets

    private var lastPrefix = ""
    private var lastProbs: [Character: Double]?

    /// Chance of each letter coming next after `prefix` (the letters typed so far in this word).
    /// nil when there's nothing to go on: at the start of a word, or after a typo no word continues.
    func nextLetter(after prefix: String) -> [Character: Double]? {
        guard ready, !prefix.isEmpty else { return nil }
        if prefix == lastPrefix { return lastProbs }
        var acc: [Character: Double] = [:]
        var total = 0.0
        let n = prefix.count
        for i in range(prefix: prefix) {
            let w = words[i]
            guard w.count > n else { continue }
            let c = w[w.index(w.startIndex, offsetBy: n)]
            guard c.isLetter else { continue }
            acc[c, default: 0] += counts[i]
            total += counts[i]
        }
        let r: [Character: Double]? = total > 0 ? acc.mapValues { $0 / total } : nil
        lastPrefix = prefix
        lastProbs = r
        return r
    }

    // MARK: Inline prediction

    /// The word you're most likely typing, when it's a clear favourite
    func completion(for prefix: String) -> String? {
        guard ready, prefix.count >= 2 else { return nil }
        var best = "", bestC = 0.0, total = 0.0
        let exact = count(prefix)
        for i in range(prefix: prefix) {
            total += counts[i]
            if words[i].count > prefix.count && counts[i] > bestC { bestC = counts[i]; best = words[i] }
        }
        guard bestC >= 300, total > 0, bestC / total >= 0.4, exact < bestC * 0.5,
              best.count - prefix.count <= 10, !Self.blocked.contains(best) else { return nil }
        return best
    }

    /// Well-known misspellings that are always fixed (Apple fixes these too), even ones common enough to be in the word list
    static let misspellings: [String: String] = ["abotu": "about", "accomodate": "accommodate", "acheive": "achieve", "adn": "and", "adress": "address", "alittle": "a little", "allready": "already", "alot": "a lot", "alredy": "already", "arent": "aren't", "arguement": "argument", "aswell": "as well", "atleast": "at least", "basicly": "basically", "beacuse": "because", "beautifull": "beautiful", "becasue": "because", "becuase": "because", "becuz": "because", "begining": "beginning", "beleive": "believe", "calender": "calendar", "cant": "can't", "comming": "coming", "completly": "completely", "concious": "conscious", "couldnt": "couldn't", "definately": "definitely", "definatly": "definitely", "didnt": "didn't", "doesnt": "doesn't", "dont": "don't", "eachother": "each other", "embarass": "embarrass", "enviroment": "environment", "everytime": "every time", "existance": "existence", "finaly": "finally", "foriegn": "foreign", "freind": "friend", "freinds": "friends", "goverment": "government", "happend": "happened", "hasnt": "hasn't", "havent": "haven't", "hes": "he's", "im": "I'm", "immediatly": "immediately", "incase": "in case", "independant": "independent", "infact": "in fact", "isnt": "isn't", "ive": "I've", "jsut": "just", "knowlege": "knowledge", "knwo": "know", "konw": "know", "lenght": "length", "libary": "library", "neccessary": "necessary", "necesary": "necessary", "noone": "no one", "noticable": "noticeable", "occassion": "occasion", "occured": "occurred", "ofcourse": "of course", "posession": "possession", "prefered": "preferred", "probaly": "probably", "probly": "probably", "publically": "publicly", "realy": "really", "reccomend": "recommend", "recieve": "receive", "recieved": "received", "recomend": "recommend", "refered": "referred", "relevent": "relevant", "rember": "remember", "remeber": "remember", "seperate": "separate", "shes": "she's", "shouldnt": "shouldn't", "succesful": "successful", "sucessful": "successful", "suprise": "surprise", "taht": "that", "teh": "the", "tendancy": "tendency", "thankyou": "thank you", "thats": "that's", "theres": "there's", "theyre": "they're", "thier": "their", "thsi": "this", "tommorow": "tomorrow", "tommorrow": "tomorrow", "tomorow": "tomorrow", "tounge": "tongue", "truely": "truly", "untill": "until", "waht": "what", "wasnt": "wasn't", "werent": "weren't", "wether": "whether", "whats": "what's", "whta": "what", "wich": "which", "wierd": "weird", "wierdest": "weirdest", "wont": "won't", "wouldnt": "wouldn't", "writting": "writing", "youre": "you're", "yuo": "you"]

    /// Texting words that are typed on purpose and never "corrected"
    static let slang: Set<String> = ["lol", "lmao", "lmfao", "omg", "idk", "tbh", "btw", "brb", "ngl", "imo", "imho", "smh", "fr", "rn",
        "ok", "okay", "ya", "yea", "yeah", "nah", "haha", "hahaha", "lmk", "wyd", "hbu", "tho", "gonna", "wanna", "gotta", "kinda",
        "bc", "pls", "plz", "thx", "ty", "np", "af", "ikr", "irl", "fyi", "asap", "tmr", "tmrw", "hmu", "istg", "ily", "jk", "nvm",
        "omw", "ppl", "sus", "ugh", "yay", "yup", "nope", "hmm", "mm", "xd", "bro", "bruh", "fam", "lit", "dm", "dms", "pic", "pics",
        "vibe", "vibes", "depop", "vinted", "insta", "ig", "tiktok", "app", "apps", "selfie", "emoji", "emojis", "wifi"]

    private static let blocked: Set<String> = ["fuck", "fucking", "fucked", "shit", "bitch", "cunt", "dick", "pussy", "asshole", "bastard", "whore", "slut", "nigger", "nigga", "fag", "faggot", "retard"]

    // MARK: Autocorrect

    private static let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    private static let pos: [Character: (Double, Double)] = {
        var m: [Character: (Double, Double)] = [:]
        for (r, row) in rows.enumerated() {
            for (i, c) in row.enumerated() { m[c] = (Double(i) + Double(r) * 0.5, Double(r)) }
        }
        return m
    }()

    static func adjacent(_ a: Character, _ b: Character) -> Bool {
        guard let p = pos[a], let q = pos[b] else { return false }
        return abs(p.0 - q.0) <= 1.01 && abs(p.1 - q.1) <= 1.01
    }

    /// A correction only when it's a clear single slip: the typed word isn't a word at all, one candidate is one
    /// key-slip away (a neighbouring key, two letters swapped, one letter extra or missing), that candidate is
    /// common, and it clearly beats every other candidate. Otherwise nothing changes; the bar still offers ideas.
    func correction(for typed: String, extra: [String] = []) -> String? {
        guard ready else { return nil }
        let w = typed.lowercased()
        if let fix = Self.misspellings[w] { return fix }
        guard w.count >= 3, count(w) == 0, !protectedLower.contains(w) else { return nil }
        let chars = Array(w)
        var scored: [String: Double] = [:]
        var slipWeight: [String: Double] = [:]      // how much of the word was mistyped, for the 80% rule
        func consider(_ c: String, cost: Double, minCount: Double = 1000) {
            let wgt = cost <= 1.1 ? 0.5 : cost < 2 ? 1.0 : Double(editDistance(w, c))
            if wgt < (slipWeight[c] ?? .infinity) { slipWeight[c] = wgt }
            let n = count(c)
            guard n >= minCount else { return }
            let s = log(n) - cost * 2.2
            if s > (scored[c] ?? -.infinity) { scored[c] = s }
        }
        let letters = Array("abcdefghijklmnopqrstuvwxyz")
        for i in 0..<chars.count {
            var d = chars; let removed = d.remove(at: i)
            let doubled = (i > 0 && chars[i - 1] == removed) || (i + 1 < chars.count && chars[i + 1] == removed)
            let slip = (i > 0 && Self.adjacent(chars[i - 1], removed)) || (i + 1 < chars.count && Self.adjacent(chars[i + 1], removed))
            if doubled || slip { consider(String(d), cost: 1.0) }
            for l in letters where l != chars[i] && Self.adjacent(chars[i], l) {
                var s = chars; s[i] = l
                consider(String(s), cost: 1.0)
            }
            if i + 1 < chars.count && chars[i] != chars[i + 1] {
                var t = chars; t.swapAt(i, i + 1)
                consider(String(t), cost: 1.1)
            }
        }
        for i in 0...chars.count {
            for l in letters {
                let doubling = (i > 0 && chars[i - 1] == l) || (i < chars.count && chars[i] == l)
                guard doubling || (i > 0 && i < chars.count) else { continue }
                var s = chars; s.insert(l, at: i)
                consider(String(s), cost: doubling ? 0.6 : 1.5)
            }
        }
        if w.count >= 6 {
            for g in extra {
                let gl = g.lowercased()
                guard scored[gl] == nil, gl.first == w.first, editDistance(w, gl) <= 2 else { continue }
                consider(gl, cost: 2.4, minCount: 5000)
            }
        }
        let ranked = scored.sorted { $0.value > $1.value }
        guard let best = ranked.first else { return nil }
        if ranked.count > 1 && best.value - ranked[1].value < log(3) { return nil }   // too close to call
        // Only when you're at least 80% of the way to the word: a neighbouring key, swapped letters or a missed
        // double letter count as half a mistake, any other slip as a whole one
        let typedRight = 1 - (slipWeight[best.key] ?? 1) / Double(max(w.count, best.key.count))
        guard typedRight >= 0.8 else { return nil }
        return best.key
    }

    /// Two words run together ("iam", "seeyou") or joined by a bottom-row letter hit instead of space
    /// ("thisbis", "seevyou"): split them when both halves are common words
    func split(_ typed: String) -> String? {
        guard ready else { return nil }
        let w = typed.lowercased()
        let own = count(w)
        guard w.count >= 3, own < 1000, !protectedLower.contains(w) else { return nil }
        let ch = Array(w)
        func ok(_ x: String) -> Double? {
            if x.count == 1 { return x == "a" || x == "i" ? log(count(x)) : nil }
            let n = count(x)
            return n >= (x.count == 2 ? 20_000 : 5_000) ? log(n) : nil
        }
        var best: (String, Double)?
        func consider(_ a: String, _ b: String, penalty: Double) {
            guard let la = ok(a), let lb = ok(b) else { return }
            let sc = la + lb - penalty
            if sc > (best?.1 ?? -.infinity) { best = (a + " " + b, sc) }
        }
        for i in 1..<ch.count { consider(String(ch[..<i]), String(ch[i...]), penalty: 0) }
        if ch.count >= 5 {
            for i in 1..<(ch.count - 1) where "cvbnm".contains(ch[i]) {
                consider(String(ch[..<i]), String(ch[(i + 1)...]), penalty: 1.5)
            }
        }
        // A joined form that's in the word list at all (a rare spelling) needs a much stronger split
        guard let b = best, b.1 >= (own == 0 ? 19 : 26) else { return nil }
        return b.0
    }

    // MARK: Suggestions bar

    /// Likely completions of what's typed, most common first (brand spellings included)
    func completions(for prefix: String, limit: Int = 4) -> [String] {
        guard ready, !prefix.isEmpty else { return [] }
        var best: [(String, Double)] = []
        for i in range(prefix: prefix) where words[i].count > prefix.count && !Self.blocked.contains(words[i]) {
            best.append((words[i], counts[i]))
        }
        best.sort { $0.1 > $1.1 }
        var out = best.prefix(limit).map(\.0)
        if prefix.count >= 2 {
            var a = 0, b = brandKeys.count
            while a < b { let m = (a + b) / 2; if brandKeys[m] < prefix { a = m + 1 } else { b = m } }
            var k = a, brands: [String] = []
            while k < brandKeys.count, brandKeys[k].hasPrefix(prefix), brands.count < 2 { brands.append(properCase[brandKeys[k]]!); k += 1 }
            out = brands + out.filter { w in !brands.contains { $0.lowercased() == w } }
        }
        return Array(out.prefix(limit))
    }
}

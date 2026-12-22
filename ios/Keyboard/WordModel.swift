import Foundation

/// A small English language model: ~47,000 words with how often each is used.
/// It powers the invisible key targets, inline predictions and autocorrect.
final class WordModel {
    static let shared = WordModel()

    private var words: [String] = []      // sorted, lowercase
    private var counts: [Double] = []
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

    /// Best correction for a word that isn't in the dictionary, weighing how common each candidate is
    /// against how far your fingers would have slipped. `extra` are guesses from Apple's spell checker.
    func correction(for typed: String, extra: [String] = []) -> String? {
        guard ready else { return nil }
        let w = typed.lowercased()
        let own = count(w)
        guard w.count >= 2, own < 3000, !Self.slang.contains(w) else { return nil }   // common words are never "corrected"
        let chars = Array(w)
        var scored: [String: Double] = [:]
        func consider(_ c: String, cost: Double) {
            let n = count(c)
            guard n > 0, n >= own * 50 else { return }     // a fix must be far more common than what was typed
            let s = log(n) - cost * 2.2
            if s > (scored[c] ?? -.infinity) { scored[c] = s }
        }
        let letters = Array("abcdefghijklmnopqrstuvwxyz'")
        for i in 0..<chars.count {
            // an extra letter typed
            var d = chars; let removed = d.remove(at: i)
            let doubled = (i > 0 && chars[i - 1] == removed) || (i + 1 < chars.count && chars[i + 1] == removed)
            let slip = (i > 0 && Self.adjacent(chars[i - 1], removed)) || (i + 1 < chars.count && Self.adjacent(chars[i + 1], removed))
            consider(String(d), cost: doubled || slip ? 1.0 : 1.6)
            // a neighbouring key hit instead
            for l in letters where l != chars[i] {
                var s = chars; s[i] = l
                consider(String(s), cost: Self.adjacent(chars[i], l) ? 1.0 : 2.4)
            }
            // two letters swapped
            if i + 1 < chars.count && chars[i] != chars[i + 1] {
                var t = chars; t.swapAt(i, i + 1)
                consider(String(t), cost: 1.2)
            }
        }
        // a letter missed out
        for i in 0...chars.count {
            for l in letters {
                var s = chars; s.insert(l, at: i)
                // a doubled letter typed once ("helo" → "hello") is the commonest slip of all
                let doubling = (i > 0 && chars[i - 1] == l) || (i < chars.count && chars[i] == l)
                consider(String(s), cost: doubling ? 0.5 : 1.7)
            }
        }
        for g in extra {
            let gl = g.lowercased()
            guard scored[gl] == nil, gl.first == w.first else { continue }
            let d = editDistance(w, gl)
            if d <= 2 { consider(gl, cost: 2.0 + Double(d - 1) * 1.6) }
        }
        guard let best = scored.max(by: { $0.value < $1.value }), best.value > log(40) - 2.2 * 1.7 else { return nil }
        return best.key
    }
}

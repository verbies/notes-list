import Foundation

/// A small English language model: ~47,000 words with how often each is used.
/// It powers the key targets, suggestions, autocorrect and slide to type (see TypingEngine.swift).
final class WordModel {
    static let shared = WordModel()

    // (not private: TypingEngine.swift scores against these directly)
    var words: [String] = []              // sorted, lowercase
    var counts: [Double] = []
    var total = 1.0
    /// All words as letter numbers back to back (a = 0 … z = 25, ' = 26); word i is bytes[offsets[i]..<offsets[i + 1]]
    var bytes: [UInt8] = []
    var offsets: [Int32] = []
    /// Running total of the counts: how common everything in a stretch of the list is together
    var cumulative: [Double] = []
    var letterRange = [(Int, Int)](repeating: (0, 0), count: 26)
    /// Which words follow which (pairs.txt): word i's followers are pairStart[i]..<pairStart[i + 1]
    var pairStart: [Int] = []
    var pairNext: [Int32] = []
    var pairProb: [Float] = []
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
        total = max(1, counts.reduce(0, +))
        offsets = [0]
        offsets.reserveCapacity(words.count + 1)
        bytes.reserveCapacity(words.count * 9)
        for w in words {
            for b in w.utf8 { bytes.append(b >= 97 && b <= 122 ? b - 97 : 26) }
            offsets.append(Int32(bytes.count))
        }
        for i in 0..<26 {
            let a = lowerBound(String(UnicodeScalar(UInt8(97 + i))))
            letterRange[i] = (a, i == 25 ? words.count : lowerBound(String(UnicodeScalar(UInt8(98 + i)))))
        }
        // Word lengths are counted in letters; a word list entry with any other character would break that
        cumulative = [0]
        cumulative.reserveCapacity(words.count + 1)
        for c in counts { cumulative.append(cumulative[cumulative.count - 1] + c) }
        loadPairs()
        countLetters()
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

    private func loadPairs() {
        pairStart = [Int](repeating: 0, count: words.count + 1)
        guard let u = Bundle.main.url(forResource: "pairs", withExtension: "txt"), let d = try? Data(contentsOf: u) else { return }
        var at = 0
        for line in d.split(separator: 10) {
            let f = line.split(separator: 32)
            guard f.count > 1, let i = index(of: String(decoding: f[0], as: UTF8.self)), i >= at else { continue }
            while at <= i { pairStart[at] = pairNext.count; at += 1 }
            for t in f.dropFirst() {
                guard let c = t.lastIndex(of: 58), let j = index(of: String(decoding: t[t.startIndex..<c], as: UTF8.self)),
                      let q = Int(String(decoding: t[t.index(after: c)...], as: UTF8.self)) else { continue }
                pairNext.append(Int32(j))
                pairProb.append(Float(exp(-Double(q) / 10)))
            }
        }
        while at <= words.count { pairStart[at] = pairNext.count; at += 1 }
    }

    // MARK: Lookup

    func index(of w: String) -> Int? {
        let i = lowerBound(w)
        return i < words.count && words[i] == w ? i : nil
    }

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
        return index(of: w).map { counts[$0] } ?? 0
    }

    func contains(_ w: String) -> Bool { count(w) > 0 }

    // MARK: Next letter, for the invisible key targets

    private var lastPrefix = "", lastPrev: String?
    private var lastProbs: [Character: Double]?
    /// How often each letter starts a word, and how often each letter follows the two before it (26 = start of word)
    private var firstLetter = [Double](repeating: 0, count: 26)
    private var trigram = [Float](repeating: 0, count: 27 * 27 * 26)

    private func countLetters() {
        for i in words.indices {
            let c = counts[i], s = Int(offsets[i]), e = Int(offsets[i + 1])
            var a = 26, b = 26
            for k in s..<e {
                let x = Int(bytes[k])
                guard x < 26 else { continue }
                if b == 26 { firstLetter[x] += c }
                // Square root, so patterns in rarer words and names count too
                trigram[(a * 27 + b) * 26 + x] += Float(c.squareRoot())
                a = b; b = x
            }
        }
    }

    /// Chance that `w` is finished and a space comes next
    func endChance(_ w: String) -> Double {
        guard ready else { return 0.4 }
        if w == lastEnd.0 { return lastEnd.1 }
        var sum = 0.0
        for i in range(prefix: w) { sum += counts[i] }
        let own = count(w)
        // Not the start of any word we know: a name, or a typo you'll finish anyway
        let r = sum == 0 ? (w.count >= 3 ? 0.35 : 0.1) : protectedLower.contains(w) ? max(0.5, own / sum) : own / sum
        lastEnd = (w, r)
        return r
    }
    private var lastEnd = ("", 0.0)

    /// Chance of each letter coming next after `prefix` (the letters typed so far in this word) and the word before it.
    /// At the start of a word that's which letters start words, leaning to words that usually follow `prev`.
    /// After a typo or in a name no word continues, so it falls back on which letters usually follow each other.
    func nextLetter(after prefix: String, prev: String? = nil) -> [Character: Double]? {
        guard ready else { return nil }
        if prefix == lastPrefix && prev == lastPrev && lastProbs != nil { return lastProbs }
        var acc = [Double](repeating: 0, count: 26)
        var sum = 0.0
        let n = prefix.utf8.count
        if prefix.isEmpty {
            let t = max(1, firstLetter.reduce(0, +))
            for i in 0..<26 { acc[i] = firstLetter[i] / t }
        } else {
            for i in range(prefix: prefix) {
                let s = Int(offsets[i])
                guard Int(offsets[i + 1]) - s > n else { continue }
                let c = Int(bytes[s + n])
                guard c < 26 else { continue }
                acc[c] += counts[i]
                sum += counts[i]
            }
            if sum > 0 { for i in 0..<26 { acc[i] /= sum } }
        }
        // Words that usually follow the last one count extra
        if let prev, let pi = index(of: prev), pairStart.count > pi + 1 {
            var f = [Double](repeating: 0, count: 26), t = 0.0
            for k in pairStart[pi]..<pairStart[pi + 1] {
                let w = Int(pairNext[k]), s = Int(offsets[w])
                guard Int(offsets[w + 1]) - s > n, n == 0 || words[w].hasPrefix(prefix) else { continue }
                let c = Int(bytes[s + n])
                if c < 26 { f[c] += Double(pairProb[k]); t += Double(pairProb[k]) }
            }
            if t > 0 {
                let lean = min(0.6, t * (n == 0 ? 1 : 3))
                for i in 0..<26 { acc[i] = acc[i] * (1 - lean) + f[i] / t * lean }
            }
        }
        if !prefix.isEmpty {
            let l = prefix.utf8.suffix(2).map { $0 >= 97 && $0 <= 122 ? Int($0) - 97 : 26 }
            let at = ((l.count == 2 ? l[0] : 26) * 27 + l[l.count - 1]) * 26
            let t = trigram[at..<(at + 26)].reduce(0, +)
            let share = sum > 0 ? 0.12 : 1.0
            if t > 0 { for i in 0..<26 { acc[i] = acc[i] * (1 - share) + Double(trigram[at + i] / t) * share } }
            else if sum == 0 { lastPrefix = prefix; lastPrev = prev; lastProbs = nil; return nil }
        }
        var r: [Character: Double] = [:]
        for i in 0..<26 where acc[i] > 0 { r[KeyGrid.letter(i)] = acc[i] }
        lastPrefix = prefix; lastPrev = prev; lastProbs = r
        return r
    }

    /// Well-known misspellings that are always fixed (Apple fixes these too), even ones common enough to be in the word list
    static let misspellings: [String: String] = ["abotu": "about", "accomodate": "accommodate", "acheive": "achieve", "adn": "and", "adress": "address", "alittle": "a little", "allready": "already", "alot": "a lot", "alredy": "already", "arent": "aren't", "arguement": "argument", "aswell": "as well", "atleast": "at least", "basicly": "basically", "beacuse": "because", "beautifull": "beautiful", "becasue": "because", "becuase": "because", "becuz": "because", "begining": "beginning", "beleive": "believe", "calender": "calendar", "cant": "can't", "comming": "coming", "completly": "completely", "concious": "conscious", "couldnt": "couldn't", "definately": "definitely", "definatly": "definitely", "didnt": "didn't", "doesnt": "doesn't", "dont": "don't", "eachother": "each other", "embarass": "embarrass", "enviroment": "environment", "everytime": "every time", "existance": "existence", "finaly": "finally", "foriegn": "foreign", "freind": "friend", "freinds": "friends", "goverment": "government", "happend": "happened", "hasnt": "hasn't", "havent": "haven't", "helo": "hello", "hes": "he's", "im": "I'm", "immediatly": "immediately", "incase": "in case", "independant": "independent", "infact": "in fact", "isnt": "isn't", "ive": "I've", "jsut": "just", "knowlege": "knowledge", "knwo": "know", "konw": "know", "lenght": "length", "libary": "library", "neccessary": "necessary", "necesary": "necessary", "noone": "no one", "noticable": "noticeable", "occassion": "occasion", "occured": "occurred", "ofcourse": "of course", "ofthe": "of the", "restaraunt": "restaurant", "resturant": "restaurant", "posession": "possession", "prefered": "preferred", "probaly": "probably", "probly": "probably", "publically": "publicly", "realy": "really", "reccomend": "recommend", "recieve": "receive", "recieved": "received", "recomend": "recommend", "refered": "referred", "relevent": "relevant", "rember": "remember", "remeber": "remember", "seperate": "separate", "shes": "she's","shiping": "shipping",  "shouldnt": "shouldn't", "succesful": "successful", "sucessful": "successful", "suprise": "surprise", "taht": "that", "teh": "the", "tendancy": "tendency", "thankyou": "thank you", "thats": "that's", "theres": "there's", "theyre": "they're", "thier": "their", "thsi": "this", "tommorow": "tomorrow", "tommorrow": "tomorrow", "tomorow": "tomorrow", "tounge": "tongue", "truely": "truly", "untill": "until", "waht": "what", "wasnt": "wasn't", "werent": "weren't", "wether": "whether", "whats": "what's", "whta": "what", "wich": "which", "wierd": "weird", "wierdest": "weirdest", "wont": "won't", "wouldnt": "wouldn't", "writting": "writing", "youre": "you're", "yuo": "you"]

    /// Texting words that are typed on purpose and never "corrected"
    static let slang: Set<String> = ["lol", "lmao", "lmfao", "omg", "idk", "tbh", "btw", "brb", "ngl", "imo", "imho", "smh", "fr", "rn",
        "ok", "okay", "ya", "yea", "yeah", "nah", "haha", "hahaha", "lmk", "wyd", "hbu", "tho", "gonna", "wanna", "gotta", "kinda",
        "bc", "pls", "plz", "thx", "ty", "np", "af", "ikr", "irl", "fyi", "asap", "tmr", "tmrw", "hmu", "istg", "ily", "jk", "nvm",
        "omw", "ppl", "sus", "ugh", "yay", "yup", "nope", "hmm", "mm", "xd", "bro", "bruh", "fam", "lit", "dm", "dms", "pic", "pics",
        "vibe", "vibes", "depop", "vinted", "insta", "ig", "tiktok", "app", "apps", "selfie", "emoji", "emojis", "wifi"]

    static let blocked: Set<String> = ["fuck", "fucking", "fucked", "shit", "bitch", "cunt", "dick", "pussy", "asshole", "bastard", "whore", "slut", "nigger", "nigga", "fag", "faggot", "retard"]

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

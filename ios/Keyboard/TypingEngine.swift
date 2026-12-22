import Foundation

// How the keyboard works out what you meant. Two layers, the way Apple's patents (US 7844914, US 8994660)
// describe the system keyboard, with the scoring from Google's published keyboard decoder (arXiv 2209.11311):
//
//  1. TapResolver, on every tap: a tap on a key types that key. Only a tap in the narrow band where two keys
//     meet is decided by which letter is likelier to come next.
//  2. WordModel.decode, when a word is finished: every tap's exact position is remembered, and the whole word is
//     matched against real words by how far each tap landed from each letter, how common the word is, and how well
//     it follows the word before. That is what makes sloppy fast typing come out right.
//
// Distances are in "key units": 1 across = one key plus its gap, 1 down = one row plus its gap.
// q is at (0, 0), a at (0.5, 1), z at (1.5, 2), exactly like the drawn keys. No UIKit here, so it can be tested alone.

struct Tap {
    var x: Double
    var y: Double
    var typed: Character        // lowercase letter (or ') that was shown when it landed
}

enum KeyGrid {
    static let rows = ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
    static let rowStart = [0.0, 0.5, 1.5]
    /// Centre of each letter, a = 0 ... z = 25
    static let centers: [(x: Double, y: Double)] = {
        var c = [(x: Double, y: Double)](repeating: (0, 0), count: 26)
        for (r, row) in rows.enumerated() {
            for (i, ch) in row.utf8.enumerated() { c[Int(ch) - 97] = (rowStart[r] + Double(i), Double(r)) }
        }
        return c
    }()
    static func index(_ c: Character) -> Int? {
        guard let a = c.asciiValue, a >= 97, a <= 122 else { return nil }
        return Int(a) - 97
    }
    static func center(_ c: Character) -> (x: Double, y: Double)? { index(c).map { centers[$0] } }
    static func letter(_ i: Int) -> Character { Character(UnicodeScalar(UInt8(97 + i))) }
    static func adjacent(_ a: Character, _ b: Character) -> Bool {
        guard let p = center(a), let q = center(b) else { return false }
        return abs(p.x - q.x) <= 1.01 && abs(p.y - q.y) <= 1.01
    }
}

enum TapResolver {
    /// Inside this much of a key (in key units from its centre) the tap is always that key. The drawn key reaches 0.42.
    static var anchorX = 0.32, anchorY = 0.32
    static var sigma = 0.26
    static var least = 0.25, most = 4.0      // how far the next-letter odds can push

    /// Which letter a tap means. `priors`: how likely each letter is to come next, if known.
    static func letter(x: Double, y: Double, priors: [Character: Double]?) -> Character {
        let row = max(0, min(2, Int(y.rounded())))
        let n = KeyGrid.rows[row].utf8.count
        let col = max(0, min(n - 1, Int((x - KeyGrid.rowStart[row]).rounded())))
        let base = Int(Array(KeyGrid.rows[row].utf8)[col]) - 97
        let c = KeyGrid.centers[base]
        guard let priors, abs(x - c.x) > anchorX || abs(y - c.y) > anchorY else { return KeyGrid.letter(base) }
        var best = base, bestScore = -Double.infinity
        for i in 0..<26 {
            let k = KeyGrid.centers[i]
            let dx = x - k.x, dy = y - k.y
            if abs(dx) > 0.75 || abs(dy) > 0.75 { continue }
            // Enough to tip a tap near the line, never enough to steal one from inside a key
            let odds = max(least, min(most, (priors[KeyGrid.letter(i)] ?? 0) * 26 * 0.5))
            let s = -(dx * dx + dy * dy) / (2 * sigma * sigma) + log(odds)
            if s > bestScore { bestScore = s; best = i }
        }
        return KeyGrid.letter(best)
    }
}

/// Learns where your thumbs really land (everyone hits a little off-centre, differently on each side of the
/// keyboard) and shifts taps back by that much. Six areas: left and right half of each letter row.
struct TouchOffsets: Codable {
    var dx = [Double](repeating: 0, count: 6)
    var dy = [Double](repeating: 0, count: 6)
    var n = [Int](repeating: 0, count: 6)

    static func zone(x: Double, y: Double) -> Int { max(0, min(2, Int(y.rounded()))) * 2 + (x < 4.75 ? 0 : 1) }

    /// Nothing until 40 taps in an area, then up to 0.12 of a key
    func corrected(x: Double, y: Double) -> (x: Double, y: Double) {
        let z = Self.zone(x: x, y: y)
        guard n[z] >= 40 else { return (x, y) }
        let lim = { (v: Double) in max(-0.12, min(0.12, v * 0.8)) }
        return (x - lim(dx[z]), y - lim(dy[z]))
    }

    /// Called with the raw taps of a word you finished and kept
    mutating func learn(raw: [(x: Double, y: Double)], word: [Character]) {
        guard raw.count == word.count else { return }
        for (t, ch) in zip(raw, word) {
            guard let c = KeyGrid.center(ch) else { continue }
            let ex = t.x - c.x, ey = t.y - c.y
            guard abs(ex) < 0.8, abs(ey) < 0.8 else { continue }
            let z = Self.zone(x: c.x, y: c.y)
            n[z] = min(n[z] + 1, 100_000)
            let rate = max(1.0 / Double(n[z]), 1.0 / 300)
            dx[z] += (ex - dx[z]) * rate
            dy[z] += (ey - dy[z]) * rate
        }
    }
}

struct WordGuess {
    var word: String
    var score: Double       // log chance of the word minus how far the taps were from it
    var cost: Double        // the taps' part alone
    var wrong: Double       // how many letters were off (a near miss counts as less than one)
}

extension WordModel {
    // Costs in nats. A tap dead centre on the neighbouring key costs 2; far-off letters are capped.
    private static let sx = 0.5, sy = 0.45, cap = 5.0

    private static func tapCosts(_ t: Tap) -> [Double] {
        var r = [Double](repeating: cap, count: 27)
        guard KeyGrid.index(t.typed) != nil else { r[26] = 0; return r }     // an apostrophe
        for i in 0..<26 {
            let dx = t.x - KeyGrid.centers[i].x, dy = t.y - KeyGrid.centers[i].y
            r[i] = min(cap, dx * dx / (2 * sx * sx) + dy * dy / (2 * sy * sy))
        }
        return r
    }

    /// Log chance of word `i`, given the word before it when that's known
    func logP(_ i: Int, prev: Int?) -> Double {
        let u = counts[i] / total
        guard let prev, pairStart.count > prev + 1 else { return log(u) }
        let a = pairStart[prev], b = pairStart[prev + 1]
        guard a < b else { return log(u) }
        var p = 0.0
        for k in a..<b where pairNext[k] == Int32(i) { p = Double(pairProb[k]); break }
        return log(0.55 * p + 0.45 * u)
    }

    /// The real words that best explain a set of taps, best first
    func decode(_ taps: [Tap], prev: String?, limit: Int = 4, minCount: Double = 250) -> [WordGuess] {
        let n = taps.count
        guard ready, n >= 2, n <= 22 else { return [] }
        let costs = taps.map(Self.tapCosts)
        let typed = taps.map { KeyGrid.index($0.typed) ?? 26 }
        // An extra tap is likeliest when two taps landed almost on top of each other
        var extra = [Double](repeating: 3.4, count: n), extraW = [Double](repeating: 0.75, count: n)
        for i in 0..<n {
            for j in [i - 1, i + 1] where j >= 0 && j < n {
                let d = hypot(taps[i].x - taps[j].x, taps[i].y - taps[j].y)
                if d < 1.15 { extra[i] = d < 0.5 ? 1.8 : 2.4; extraW[i] = 0.5 }
            }
        }
        let prevI = prev.flatMap { index(of: $0) }

        // First letters worth trying: near the first tap, or near the second (first tap extra, or the two swapped)
        var firsts = Set<Int>()
        for i in 0..<26 where costs[0][i] <= 3.2 || costs[1][i] <= 0.6 { firsts.insert(i) }

        var out: [WordGuess] = []
        var bar = Double.infinity            // worst cost still worth finishing
        let W = 26
        var d = [Double](repeating: 0, count: 3 * W), w = [Double](repeating: 0, count: 3 * W)
        for f in firsts.sorted(by: { costs[0][$0] < costs[0][$1] }) {
            let (lo, hi) = letterRange[f]
            for wi in lo..<hi {
                let s = Int(offsets[wi]), m = Int(offsets[wi + 1]) - s
                if m > n + 2 || m < n - 1 || m > W - 2 || counts[wi] < minCount { continue }
                // Row by row over the taps; d = cost, w = letters off
                d[0] = 0; w[0] = 0
                for j in 1...m {
                    let c = Int(bytes[s + j - 1])
                    let dbl = j > 1 && bytes[s + j - 1] == bytes[s + j - 2]
                    d[j] = d[j - 1] + (c == 26 ? 0.6 : dbl ? 0.9 : j == 1 ? 4.6 : 3.4)
                    w[j] = w[j - 1] + (c == 26 ? 0.1 : dbl ? 0.5 : 0.75)
                }
                var dead = false
                for i in 1...n {
                    let cur = (i % 3) * W, up = ((i - 1) % 3) * W, up2 = ((i + 1) % 3) * W
                    d[cur] = d[up] + extra[i - 1] + (i == 1 ? 1 : 0); w[cur] = w[up] + extraW[i - 1]
                    var rowMin = d[cur]
                    for j in 1...m {
                        let c = Int(bytes[s + j - 1])
                        let sc = costs[i - 1][c]
                        var best = d[up + j - 1] + sc
                        var bw = w[up + j - 1] + (typed[i - 1] == c ? 0 : sc <= 0.8 ? 0.25 : sc <= 3 ? 0.5 : 1)
                        let e = d[up + j] + extra[i - 1]
                        if e < best { best = e; bw = w[up + j] + extraW[i - 1] }
                        let dbl = j > 1 && bytes[s + j - 1] == bytes[s + j - 2]
                        let miss = d[cur + j - 1] + (c == 26 ? 0.6 : dbl ? 0.9 : 3.4)
                        if miss < best { best = miss; bw = w[cur + j - 1] + (c == 26 ? 0.1 : dbl ? 0.5 : 0.75) }
                        if i > 1 && j > 1 {
                            let p = Int(bytes[s + j - 2])
                            if p != c {
                                let sw = d[up2 + j - 2] + 2.0 + costs[i - 1][p] + costs[i - 2][c]
                                if sw < best { best = sw; bw = w[up2 + j - 2] + 0.5 }
                            }
                        }
                        d[cur + j] = best; w[cur + j] = bw
                        if best < rowMin { rowMin = best }
                    }
                    if rowMin > 9 || rowMin > bar + 12 { dead = true; break }
                }
                if dead { continue }
                let end = (n % 3) * W + m
                if d[end] > 9 { continue }
                bar = min(bar, d[end])
                out.append(WordGuess(word: words[wi], score: logP(wi, prev: prevI) - d[end], cost: d[end], wrong: w[end]))
            }
        }
        out.sort { $0.score > $1.score }
        return Array(out.prefix(limit))
    }

    /// What a finished word should have been, or nil to leave it exactly as typed.
    /// Only for something that isn't a word, only when one real word clearly explains the taps better than anything
    /// else, and only when at least 80% of it was right. `isReal`: Apple's spell checker, asked only about the rare
    /// entries at the bottom of the word list (some of those are typos people make often, like "thr").
    func correction(for typed: String, taps: [Tap], prev: String?, isReal: (String) -> Bool = { _ in false }) -> String? {
        guard ready else { return nil }
        let w = typed.lowercased()
        if let fix = Self.misspellings[w] { return fix }
        let own = count(w)
        // Two-letter entries below this are mostly initials and noise ("ae", "ga"); the ones people type on purpose are in shortForms
        guard w.count >= 2, own < (w.count == 2 ? 8000 : 1500), !protectedLower.contains(w) else { return nil }
        if w.count == 2 && Self.shortForms.contains(w) { return nil }
        let t = taps.count == w.count ? taps : Self.centerTaps(w)
        let g = decode(t, prev: prev, limit: 6)
        guard let best = g.first(where: { $0.word != w }), !Self.blocked.contains(best.word) else { return nil }
        let len = Double(max(w.count, best.word.count))
        guard 1 - best.wrong / len >= (w.count == 2 ? 0.75 : 0.8) else { return nil }
        // "heyy", "sooo": a letter held on to on purpose
        let tail = Array(w)
        if tail[tail.count - 1] == tail[tail.count - 2], w.hasPrefix(best.word) { return nil }
        // As if the thing you typed were itself a rare word: a fix has to beat that
        let literal = zip(t, w).reduce(0.0) { s, p in
            guard let i = KeyGrid.index(p.1) else { return s }
            return s + Self.tapCosts(p.0)[i]
        }
        let next = g.first { $0.word != best.word && $0.word != w }
        let lead = best.score - (next?.score ?? -.infinity)
        guard best.score > Self.unknownWord - literal, lead >= (w.count == 2 ? 2.5 : 0.6) else { return nil }
        if w.count == 2 && best.score < -8 { return nil }
        if own > 0 {
            // A rare entry in the list: only when the common word is far likelier and Apple doesn't know this one either
            guard best.score - (log(own / total) - literal) >= 5, !isReal(typed) else { return nil }
        }
        return best.word
    }
    private static let unknownWord = -16.5
    private static let shortForms: Set<String> = ["tx", "nj", "nc", "sc", "ny", "ca", "uk", "eu", "rn", "bc", "fb", "gm", "gn", "jk", "nm", "np", "ty", "yw", "ur", "tv", "pc", "id", "dm", "ig", "yt", "vs", "ft", "lb", "oz", "cm", "mm", "km", "kg", "pm", "am", "st", "rd", "hr", "hq", "ai", "ui", "ux", "qr", "pr", "ps", "ox", "ax", "pi", "pa", "ma", "xx", "mr", "ms", "dr", "jr", "oy", "en", "es", "le", "un", "du", "te", "mi", "su", "xl", "xs", "sm", "lg", "fl", "az", "va", "wa", "co", "de", "la", "el", "ew", "aw", "eh", "uh", "um", "hm", "ow", "oi", "yo", "ya", "ye", "ex", "gg", "gl", "wp", "tf", "af", "fs", "gf", "bf", "ok", "kk", "lo", "hi", "ha", "he", "bs", "os", "ip", "io"]

    static func centerTaps(_ w: String) -> [Tap] {
        w.map { c in let p = KeyGrid.center(c) ?? (0, 0); return Tap(x: p.x, y: p.y, typed: c) }
    }

    /// Two words run together ("seeyou"), or joined by a bottom-row letter hit instead of space ("thisbis").
    /// With real taps, a joining letter only counts if the tap landed low on its key, toward the space bar.
    func split(_ typed: String, taps: [Tap] = []) -> String? {
        guard ready else { return nil }
        let w = typed.lowercased()
        let own = count(w)
        guard w.count >= 3, own < 1000, !protectedLower.contains(w) else { return nil }
        let ch = Array(w)
        func ok(_ x: String) -> Double? {
            let n = count(x)
            if x.count == 1 { return x == "a" || x == "i" ? log(n) : nil }
            return n >= (x.count == 2 ? 20_000 : 3_000) ? log(n) : nil
        }
        var best: (String, Double)?
        func consider(_ a: String, _ b: String, penalty: Double) {
            guard let la = ok(a), let lb = ok(b) else { return }
            var sc = la + lb - penalty
            if let i = index(of: a), let j = index(of: b) {
                let gain = logP(j, prev: i) - log(counts[j] / total)
                sc += max(-1, min(3, gain))
            }
            if sc > (best?.1 ?? -.infinity) { best = (a + " " + b, sc) }
        }
        for i in 1..<ch.count { consider(String(ch[..<i]), String(ch[i...]), penalty: 0) }
        if ch.count >= 5 {
            for i in 1..<(ch.count - 1) where "xcvbnm".contains(ch[i]) {
                let high = taps.count == ch.count ? max(0, 2.15 - taps[i].y) * 12 : 0
                consider(String(ch[..<i]), String(ch[(i + 1)...]), penalty: 1.5 + high)
            }
        }
        guard let b = best, b.1 >= (own == 0 ? 19.5 : 26) else { return own == 0 ? splitMany(ch, taps: taps) : nil }
        return b.0
    }

    /// Three or more common words with every space missed ("ismetyping")
    private func splitMany(_ ch: [Character], taps: [Tap]) -> String? {
        let n = ch.count
        guard n >= 7, n <= 30 else { return nil }
        // at[i]: the best way to cut up the first i letters
        var at = [(score: Double, words: [String])?](repeating: nil, count: n + 1)
        at[0] = (0, [])
        for i in 0..<n {
            guard let from = at[i] else { continue }
            for j in (i + 1)...min(n, i + 14) {
                let w = String(ch[i..<j]), c = count(w)
                guard w.count == 1 ? (w == "a" || w == "i") : c >= (w.count == 2 ? 300_000 : 3_000) else { continue }
                let s = from.score + log(c / total)
                if at[j] == nil || s > at[j]!.score { at[j] = (s, from.words + [w]) }
                // a bottom-row letter hit in place of the space
                if j + 1 < n, "xcvbnm".contains(ch[j]), taps.count != n || taps[j].y > 2.1 {
                    let k = s - 4
                    if at[j + 1] == nil || k > at[j + 1]!.score { at[j + 1] = (k, from.words + [w]) }
                }
            }
        }
        guard let r = at[n], r.words.count >= 3, r.words.count <= 6, r.words.filter({ $0.count == 1 }).count <= 1,
              r.score / Double(r.words.count) > -7.6 else { return nil }
        return r.words.joined(separator: " ")
    }

    /// The words that most often follow `word`
    func following(_ word: String, limit: Int = 3) -> [String] {
        guard ready, let i = index(of: word), pairStart.count > i + 1 else { return [] }
        var r: [String] = []
        for k in pairStart[i]..<pairStart[i + 1] {
            let w = words[Int(pairNext[k])]
            if Self.blocked.contains(w) { continue }
            r.append(w)
            if r.count >= limit { break }
        }
        return r
    }

    // MARK: Slide to type

    /// Words for a finger path over the letters (points in key units), best first. The path has to start and end near
    /// the word's first and last letters, pass its letters in order, and have the same overall shape.
    func decodeSwipe(_ raw: [(x: Double, y: Double)], prev: String?, limit: Int = 4) -> [String] {
        guard ready, raw.count >= 3 else { return [] }
        let N = 40
        let path = Self.resample(raw, N)
        let len = Self.length(raw)
        guard len > 0.8, let a = raw.first, let z = raw.last else { return [] }
        func near(_ p: (x: Double, y: Double)) -> [Int] {
            let ds = (0..<26).map { (i: $0, d: hypot(KeyGrid.centers[$0].x - p.x, KeyGrid.centers[$0].y - p.y)) }.sorted { $0.d < $1.d }
            return ds.prefix(5).filter { $0.d < 1.35 }.map(\.i)
        }
        let firsts = near(a), lasts = Set(near(z))
        let prevI = prev.flatMap { index(of: $0) }
        var out: [(String, Double)] = []
        var pts: [(x: Double, y: Double)] = []
        var line = [Double](repeating: 0, count: N)
        for f in firsts {
            let (lo, hi) = letterRange[f]
            for wi in lo..<hi {
                let s = Int(offsets[wi]), e = Int(offsets[wi + 1])
                guard e - s >= 2, counts[wi] >= 150, lasts.contains(Int(bytes[e - 1])) else { continue }
                pts.removeAll(keepingCapacity: true)
                var prevC: UInt8 = 255, tl = 0.0
                for k in s..<e {
                    let c = bytes[k]
                    if c == 26 || c == prevC { continue }
                    let p = KeyGrid.centers[Int(c)]
                    if let l = pts.last { tl += hypot(p.x - l.x, p.y - l.y) }
                    pts.append(p); prevC = c
                }
                guard pts.count >= 2, abs(tl - len) < 1.6 + 0.3 * tl else { continue }
                // Every letter, in order, near the path (the best way to line the letters up with it)
                for k in 0..<N { line[k] = 0 }
                for p in pts {
                    var reach = Double.infinity
                    for k in 0..<N {
                        reach = min(reach, line[k])        // letters before this one, matched at or before k
                        let dx = path[k].x - p.x, dy = path[k].y - p.y
                        line[k] = reach + dx * dx + dy * dy
                    }
                }
                let miss = line.min() ?? 0
                if miss > 6 { continue }
                let t = Self.resample(pts, N)
                var shape = 0.0
                for k in 0..<N {
                    let dx = path[k].x - t[k].x, dy = path[k].y - t[k].y
                    shape += dx * dx + dy * dy
                }
                shape /= Double(N)
                let ends = pow(hypot(pts[0].x - a.x, pts[0].y - a.y), 2) + pow(hypot(pts[pts.count - 1].x - z.x, pts[pts.count - 1].y - z.y), 2)
                let cost = shape * 14 + miss * 2.2 + ends * 1.6
                if cost > 16 { continue }
                out.append((words[wi], logP(wi, prev: prevI) - cost))
            }
        }
        out.sort { $0.1 > $1.1 }
        return out.prefix(limit).map(\.0)
    }

    static func length(_ p: [(x: Double, y: Double)]) -> Double {
        var l = 0.0
        for i in 1..<max(1, p.count) where p.count > 1 { l += hypot(p[i].x - p[i - 1].x, p[i].y - p[i - 1].y) }
        return l
    }
    static func resample(_ p: [(x: Double, y: Double)], _ n: Int) -> [(x: Double, y: Double)] {
        let total = length(p)
        guard total > 0, p.count > 1 else { return [(x: Double, y: Double)](repeating: p.first ?? (0, 0), count: n) }
        let step = total / Double(n - 1)
        var out = [p[0]], seg = 1, walked = 0.0, segLen = hypot(p[1].x - p[0].x, p[1].y - p[0].y)
        out.reserveCapacity(n)
        for k in 1..<n {
            let want = Double(k) * step
            while seg < p.count - 1 && walked + segLen < want {
                walked += segLen; seg += 1
                segLen = hypot(p[seg].x - p[seg - 1].x, p[seg].y - p[seg - 1].y)
            }
            let f = segLen > 0 ? min(1, (want - walked) / segLen) : 1
            out.append((p[seg - 1].x + (p[seg].x - p[seg - 1].x) * f, p[seg - 1].y + (p[seg].y - p[seg - 1].y) * f))
        }
        return out
    }
}

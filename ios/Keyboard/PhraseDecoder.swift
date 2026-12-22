import Foundation

// Autocorrect for what fast thumbs really produce: letters wrong, missing, extra or swapped, and spaces missed or hit
// as a bottom-row letter, all in the same run of taps ("thsibis" = "this is"). Every way of reading the taps as one to
// four words is followed at once, letter by letter, and the likeliest reading wins.

struct Phrase { var text: String; var words: Int; var score: Double; var cost: Double; var wrong: Double }

extension WordModel {
    private struct Path {
        var lo: Int, hi: Int, depth: Int            // words[lo..<hi] all start with the letters read so far
        var cost: Double, wrong: Double, lm: Double
        var rank: Double
        var last: Int                               // the word before this one
        var done: SIMD4<Int32>, count: Int          // the words already finished
        var skipped = false
    }

    /// The part of lo..<hi whose letter at `depth` is c (they're sorted, ' before a)
    private func narrow(_ lo: Int, _ hi: Int, _ depth: Int, _ c: Int) -> (Int, Int)? {
        let want = c == 26 ? -1 : c
        func at(_ i: Int) -> Int {
            let s = Int(offsets[i]) + depth
            if s >= Int(offsets[i + 1]) { return -2 }
            let b = Int(bytes[s]); return b == 26 ? -1 : b
        }
        var a = lo, b = hi
        while a < b { let m = (a + b) / 2; if at(m) < want { a = m + 1 } else { b = m } }
        guard a < hi, at(a) == want else { return nil }
        let start = a; b = hi
        while a < b { let m = (a + b) / 2; if at(m) <= want { a = m + 1 } else { b = m } }
        return (start, a)
    }

    func phrases(_ taps: [Tap], prev: String?, limit: Int = 4) -> [Phrase] {
        let n = taps.count
        guard ready, n >= 2, n <= 32, cumulative.count == words.count + 1 else { return [] }
        var costs = taps.map(Self.tapCosts)
        // Spelling slips, not thumb slips: a vowel for another vowel, c for s or k, and so on
        if n >= 5 { for i in 0..<n { if let k = KeyGrid.index(taps[i].typed) { for c in Self.soundsLike[k] { costs[i][c] = min(costs[i][c], 3.3) } } } }
        let typed = taps.map { KeyGrid.index($0.typed) ?? 26 }
        var extra = [Double](repeating: 4.0, count: n)
        for i in 0..<n { for j in [i - 1, i + 1] where j >= 0 && j < n {
            let d = hypot(taps[i].x - taps[j].x, taps[i].y - taps[j].y)
            if d < 1.15 { extra[i] = min(extra[i], d < 0.5 ? 2.2 : 3.2) }
        } }
        let first = prev.flatMap { index(of: $0) } ?? -1
        var beams = [[Path]](repeating: [], count: n + 3)
        var top = [Double](repeating: -.infinity, count: n + 3)
        beams[0] = [Path(lo: 0, hi: words.count, depth: 0, cost: 0, wrong: 0, lm: 0, rank: 0, last: first, done: .zero, count: 0)]
        let maxWrong = Double(n) * 0.55 + 0.6
        var finals: [Phrase] = []

        func push(_ i: Int, _ p: Path) {
            guard p.wrong <= maxWrong, p.cost <= 7 + Double(n) * 1.15 else { return }
            var q = p
            q.rank = p.lm - p.cost + (p.depth == 0 ? -2 : log(max(1, cumulative[p.hi] - cumulative[p.lo]) / total))
            if q.rank < top[i] - 11 { return }
            if q.rank > top[i] { top[i] = q.rank }
            beams[i].append(q)
        }

        for i in 0...n {
            // Letters missed out stay on the same tap, so this grows the list it is reading
            trim(&beams[i])
            var k = 0
            let settled = beams[i].count
            while k < beams[i].count {
                let p = beams[i][k]; k += 1
                // The word so far is a whole word
                if p.depth > 0, Int(offsets[p.lo + 1] - offsets[p.lo]) == p.depth {
                    let c = counts[p.lo], several = i < n || p.count > 0
                    let fine = several ? (p.depth == 1 ? (words[p.lo] == "a" || words[p.lo] == "i") : c >= (p.depth == 2 ? 60_000 : p.depth == 3 ? 6_000 : 2_000)) : c >= 250 && p.depth > 1
                    if fine && !Self.blocked.contains(words[p.lo]) {
                        let lm = p.lm + logP(p.lo, prev: p.last < 0 ? nil : p.last)
                        if i == n {
                            let all = (0..<p.count).map { words[Int(p.done[$0])] } + [words[p.lo]]
                            finals.append(Phrase(text: all.joined(separator: " "), words: all.count, score: lm - p.cost * 1.25, cost: p.cost, wrong: p.wrong))
                        } else if p.count < 3 {
                            var d = p.done; d[p.count] = Int32(p.lo)
                            var q = Path(lo: 0, hi: words.count, depth: 0, cost: p.cost + 1.3, wrong: p.wrong + 0.35, lm: lm, rank: 0, last: p.lo, done: d, count: p.count + 1)
                            push(i, q)                                      // space missed altogether
                            if taps[i].y > 1.6, i + 1 < n {                 // space hit as x c v b n m
                                q.cost = p.cost + 0.9 + max(0, 2.3 - taps[i].y) * 5
                                q.wrong = p.wrong + 0.35
                                push(i + 1, q)
                            }
                        }
                    }
                }
                if i < n {
                    for c in 0..<27 where costs[i][c] < 6.4 {
                        guard let (a, b) = narrow(p.lo, p.hi, p.depth, c) else { continue }
                        var q = p; q.lo = a; q.hi = b; q.depth += 1; q.skipped = false
                        q.cost += costs[i][c]
                        q.wrong += typed[i] == c ? 0 : costs[i][c] <= 0.8 ? 0.25 : costs[i][c] <= 3 ? 0.5 : 1
                        push(i + 1, q)
                    }
                    var q = p; q.cost += extra[i]; q.wrong += extra[i] < 3.5 ? 0.5 : 0.75; q.skipped = true
                    push(i + 1, q)                                          // an extra tap
                    if i + 1 < n {                                          // two letters the wrong way round
                        for c in 0..<26 where costs[i + 1][c] < 1 {
                            guard let (a, b) = narrow(p.lo, p.hi, p.depth, c) else { continue }
                            for d in 0..<26 where d != c && costs[i][d] < 1 {
                                guard let (e, f) = narrow(a, b, p.depth + 1, d) else { continue }
                                var q = p; q.lo = e; q.hi = f; q.depth += 2; q.skipped = false
                                q.cost += 1.9 + costs[i + 1][c] + costs[i][d]; q.wrong += 0.5
                                push(i + 2, q)
                            }
                        }
                    }
                }
                // A letter that never got typed (only from the best paths, one at a time)
                if !p.skipped, k <= min(settled, 30) {
                    let before = p.depth > 0 ? Int(bytes[Int(offsets[p.lo]) + p.depth - 1]) : -1
                    for c in 0..<27 {
                        guard let (a, b) = narrow(p.lo, p.hi, p.depth, c) else { continue }
                        var q = p; q.lo = a; q.hi = b; q.depth += 1; q.skipped = true
                        q.cost += c == 26 ? 0.6 : c == before ? 0.9 : p.depth == 0 ? 4.2 : 3.5
                        q.wrong += c == 26 ? 0.1 : c == before ? 0.5 : 0.75
                        push(i, q)
                    }
                }
            }
            beams[i] = []
        }
        finals.sort { $0.score > $1.score }
        var seen = Set<String>()
        return Array(finals.filter { seen.insert($0.text).inserted }.prefix(limit))
    }

    private func trim(_ b: inout [Path]) {
        b.sort { $0.rank > $1.rank }
        var seen = Set<Int>(), out: [Path] = []
        for p in b {
            guard let t = b.first?.rank, p.rank > t - 11, out.count < 90 else { break }
            var h = Hasher(); h.combine(p.lo); h.combine(p.depth); h.combine(p.done)
            if seen.insert(h.finalize()).inserted { out.append(p) }
        }
        b = out
    }

    private static let soundsLike: [[Int]] = {
        var r = [[Int]](repeating: [], count: 26)
        for g in ["aeiou", "iy", "cs", "ck", "sz", "gj", "fv"] {
            let l = g.utf8.map { Int($0) - 97 }
            for a in l { for b in l where a != b { r[a].append(b) } }
        }
        return r
    }()

    /// What a finished run of letters should have been: one word or several, or nil to leave it as typed.
    /// Needs `match` of it to be right (0.6 = 60%).
    func fix(_ typed: String, taps: [Tap], prev: String?, match: Double = 0.6, isReal: (String) -> Bool = { _ in false }) -> String? {
        guard ready else { return nil }
        // "lmaoo", "okayyy": slang held on to for effect
        var short = typed.lowercased()
        while short.count > 2, let e = short.last, short.dropLast().last == e {
            short.removeLast()
            if protectedLower.contains(short) { return nil }
        }
        return likeliest(typed, taps: taps, prev: prev, match: match, isReal: isReal) ?? split(typed, taps: taps)
    }

    /// How sloppy the taps are decides how far a fix may go: taps in the middle of their keys were meant,
    /// taps on the edges could have been the key next door.
    private func likeliest(_ typed: String, taps: [Tap], prev: String?, match: Double, isReal: (String) -> Bool) -> String? {
        let w = typed.lowercased(), n = Double(w.count)
        if let f = Self.misspellings[w] { return f }
        let real = taps.count == w.count
        let t = real ? taps : Self.centerTaps(w)
        let literal = zip(t, w).reduce(0.0) { s, p in KeyGrid.index(p.1).map { s + Self.tapCosts(p.0)[$0] } ?? s }
        // A letter on its own that isn't a word: next to I it's I, next to A it's A (u, k, r and so on are left: people mean those)
        if w.count == 1 {
            guard real, let c = w.first, "oljqsz".contains(c) else { return nil }
            let k = Self.tapCosts(t[0]), i = k[8], a = k[0]
            return min(i, a) < 2.6 ? (i < a ? "i" : "a") : nil
        }
        let own = count(w), sloppy = literal / n
        if protectedLower.contains(w) || (Set(w).count <= 2 && w.count > 3) { return nil }
        if w.count == 2, Self.shortForms.contains(w), sloppy < 0.35 || !real { return nil }
        let cap = 3 + 0.75 * n + 2.5 * literal
        let g = phrases(t, prev: prev, limit: 8).filter { $0.cost <= cap }
        guard let best = g.first(where: { $0.text != w }) else { return nil }
        guard 1 - best.wrong / Double(max(w.count, best.text.count)) >= match - min(0.2, sloppy * 0.5) - (w.count < 4 ? 0.1 : 0) else { return nil }
        // "heyy", "sooo": a letter held on to on purpose
        let l = Array(w)
        if l[l.count - 1] == l[l.count - 2], w.hasPrefix(best.text) { return nil }
        if own >= Self.commonEnough || (own > 0 && w.count > 2) {
            // It's a word already. Only change it when your taps were off-centre and the other word fits both them and
            // the word before far better ("nut" typed on the edge of B, after a comma: "but")
            guard let i = index(of: w) else { return nil }
            let kept = logP(i, prev: prev.flatMap { index(of: $0) }) - literal * 1.25
            let margin = own >= 1500 ? Self.realWordMargin : best.words > 1 ? 1 : max(3, 5 - 4 * sloppy)
            guard best.score - kept >= margin, own < 1500 || (real && sloppy > 0.22 && best.words == 1) else { return nil }
            if own < 1500 && sloppy < 0.3 && isReal(typed) { return nil }
            return best.text
        }
        // As if what you typed were a word we've never heard of; longer runs are less and less likely to be one
        let unknown = -(14 + 1.05 * n) - literal * 2.2
        let next = g.first { $0.text != best.text && $0.text != w }
        guard best.score > unknown, best.words > 1 && (next?.words ?? 1) > 1 || best.score - (next?.score ?? -.infinity) >= (w.count == 2 && !real ? 2 : 0.15) else { return nil }
        return best.text
    }
    /// Two-letter entries rarer than this are initials and noise
    private static let commonEnough = 20_000.0
    static var realWordMargin = 3.0
}

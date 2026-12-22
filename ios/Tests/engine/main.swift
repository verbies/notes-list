import Foundation

// Simulated typing: every sentence is "typed" with taps scattered around each key the way real thumbs scatter them.
struct RNG: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s } }
var rng = RNG(s: 88172645463325252)
func gauss() -> Double { let u = Double.random(in: 1e-9..<1, using: &rng), v = Double.random(in: 0..<1, using: &rng); return sqrt(-2 * log(u)) * cos(2 * .pi * v) }

let m = WordModel.shared
m.loadInBackground()
let t0 = Date()
while !m.ready { usleep(2000) }
print(String(format: "loaded %d words, %d pairs in %.0f ms", m.words.count, m.pairNext.count, Date().timeIntervalSince(t0) * 1000))

let text = """
hey are you coming over later tonight because i was thinking we could order some food and watch a movie
i just got home from work and i am so tired but i still need to finish cleaning the kitchen before bed
can you send me the address again i lost the message you sent yesterday
thank you so much for your help with the package it finally arrived this morning
what time does the store close on sunday i need to return these shoes before the end of the week
sorry i missed your call i was driving and my phone was in the other room when i got back
let me know when you are ready and i will come pick you up in front of the building
the weather has been really nice lately so we should go to the beach this weekend with everyone
i think the best thing to do is wait until they answer and then decide what we want to say
do you remember the name of that restaurant we went to last month with your brother
my package has been shipped and should be there by friday please leave a review when you receive it
this is probably the worst idea you have ever had but honestly it might actually work
we need more milk and bread and maybe some chicken for dinner tomorrow night
how much would you charge for shipping if i bought two of them at the same time
i cannot believe how fast the time went by it feels like we just started yesterday
please make sure the door is locked before you leave the house in the morning
she said that she would be here around seven but nobody has heard from her since
could you take a picture of the label and send it to me so i can check the size
i will be there in about ten minutes traffic is terrible right now near the airport
that sounds great to me just tell me where to meet you and what i should bring
""".split(separator: "\n").map { $0.split(separator: " ").map(String.init) }

func oldLetter(x: Double, y: Double, priors: [Character: Double]?) -> Character {   // build 10's rule
    let row = max(0, min(2, Int(y.rounded())))
    var bd = 1e9, b = 0
    for i in 0..<26 where Int(KeyGrid.centers[i].y) == row { let q = abs(KeyGrid.centers[i].x - x); if q < bd { bd = q; b = i } }
    guard let priors else { return KeyGrid.letter(b) }
    var best = b, bs = -1.0
    for i in 0..<26 {
        let dx = x - KeyGrid.centers[i].x, dy = y - KeyGrid.centers[i].y
        if abs(dx) > 1.6 || abs(dy) > 1.3 { continue }
        let s = exp(-(dx * dx + dy * dy) / (2 * 0.38 * 0.38)) * min(4, max(0.5, 0.5 + 13 * (priors[KeyGrid.letter(i)] ?? 0)))
        if s > bs { bs = s; best = i }
    }
    return KeyGrid.letter(best)
}

enum Mode { case nearest, old, oldStale, new }
func run(_ mode: Mode, sigma: Double, seed: UInt64, verbose: Bool = false) -> (key: Double, stolen: Double, word: Double, fixed: Double, ms: Double) {
    rng = RNG(s: seed)
    var keys = 0, wrongKeys = 0, stolen = 0, words = 0, wrongRaw = 0, wrongFinal = 0, worst = 0.0
    for _ in 0..<6 { for s in text {
        var prev: String? = nil
        for w in s {
            var taps: [Tap] = []
            for ch in w {
                let c = KeyGrid.center(ch)!
                let x = c.x + gauss() * sigma, y = c.y + gauss() * sigma
                let pre = String(taps.map(\.typed))
                let k: Character
                switch mode {
                case .nearest: k = TapResolver.letter(x: x, y: y, priors: nil)
                case .old: k = oldLetter(x: x, y: y, priors: m.nextLetter(after: pre))
                case .oldStale: k = oldLetter(x: x, y: y, priors: m.nextLetter(after: String(pre.dropLast())))
                case .new: k = TapResolver.letter(x: x, y: y, priors: m.nextLetter(after: pre, prev: prev))
                }
                keys += 1
                if k != ch { wrongKeys += 1; if abs(x - c.x) < 0.42 && abs(y - c.y) < 0.4 { stolen += 1 } }
                taps.append(Tap(x: x, y: y, typed: k))
            }
            let typed = String(taps.map(\.typed))
            words += 1
            if typed != w { wrongRaw += 1 }
            let a = Date()
            let out = mode == .new ? (m.fix(typed, taps: taps, prev: prev, isReal: { ["cor","mire","mater","tso"].contains($0) }) ?? typed) : typed
            worst = max(worst, Date().timeIntervalSince(a) * 1000)
            if out.lowercased() != w { wrongFinal += 1; if verbose { print("  \(w): typed \(typed) -> \(out)  ", m.decode(taps, prev: prev, limit: 3).map { "\($0.word) \(String(format: "%.1f/%.1f/%.2f", $0.score, $0.cost, $0.wrong))" }) } }
            prev = w
        }
    } }
    return (100 * Double(wrongKeys) / Double(keys), 100 * Double(stolen) / Double(keys), 100 * Double(wrongRaw) / Double(words), 100 * Double(wrongFinal) / Double(words), worst)
}
// Names and slang: nothing here may be pushed toward ordinary words
func odd(_ sigma: Double) -> Double {
    rng = RNG(s: 5); var n = 0, bad = 0
    for _ in 0..<40 { for w in ["verbies","kubectl","jaylon","wagwan","skibidi","rizz","depop","zaid","xoxo","delulu","kaylee","yeezy","nguyen","siobhan","qwest","mochi"] {
        var pre = ""
        for ch in w { let c = KeyGrid.center(ch)!
            let k = TapResolver.letter(x: c.x + gauss() * sigma, y: c.y + gauss() * sigma, priors: m.nextLetter(after: pre)); n += 1
            if k != ch { bad += 1 }; pre.append(k) }
    } }
    return 100 * Double(bad) / Double(n)
}
if CommandLine.arguments.contains("-sweep") {
    for an in [0.24, 0.28, 0.32, 0.36] { for sg in [0.26, 0.31, 0.36] { for (lo, hi) in [(0.4, 2.5), (0.25, 4.0), (0.12, 6.0), (0.05, 8.0)] {
        TapResolver.anchorX = an; TapResolver.anchorY = an; TapResolver.sigma = sg; TapResolver.least = lo; TapResolver.most = hi
        let r = [0.2, 0.26].map { run(.new, sigma: $0, seed: 4242) }
        print(String(format: "SWEEP anchor %.2f sigma %.2f odds %.2f-%.1f | .20: letters %.2f stolen %.2f final %.1f | .26: letters %.2f stolen %.2f final %.1f | names .20 %.2f .26 %.2f", an, sg, lo, hi, r[0].key, r[0].stolen, r[0].fixed, r[1].key, r[1].stolen, r[1].fixed, odd(0.2), odd(0.26)))
    } } }
    exit(0)
}
for sg in [0.18, 0.22, 0.26, 0.30] {
    print("scatter \(sg) of a key")
    for (n, md) in [("new", Mode.new)] {
        let r = run(md, sigma: sg, seed: 4242)
        print("  \(n) " + String(format: "wrong letters %5.2f%%  taken from inside a key %5.2f%%  wrong words %5.1f%%  after space %5.1f%%  slowest %.1f ms", r.key, r.stolen, r.word, r.fixed, r.ms))
    }
}
var bad = 0
func expect(_ typed: String, _ want: String?, prev: String? = nil) {
    let got = m.fix(typed, taps: [], prev: prev, isReal: { ["cor","mire","ley","tso"].contains($0) })
    if got?.lowercased() != want?.lowercased() { bad += 1; print("  MISS \(typed): got \(got ?? "(unchanged)"), wanted \(want ?? "(unchanged)")", m.decode(WordModel.centerTaps(typed), prev: prev, limit: 3).map { "\($0.word) \(String(format: "%.1f/%.1f/%.2f", $0.score, $0.cost, $0.wrong))" }) }
}
print("typed cleanly, should be fixed")
for (a, b) in [("teh", "the"), ("thr", "the"), ("tge", "the"), ("helo", "hello"), ("becuase", "because"), ("tomorow", "tomorrow"), ("definately", "definitely"), ("wprk", "work"), ("hoise", "house"), ("freind", "friend"), ("abiut", "about"), ("shoild", "should"), ("peopel", "people"), ("whrre", "where"), ("tonigjt", "tonight"), ("restaraunt", "restaurant"), ("packge", "package"), ("shiping", "shipping"), ("tommorow", "tomorrow"), ("beutiful", "beautiful"), ("somthing", "something"), ("wouod", "would"), ("gping", "going"), ("yoi", "you"), ("rhe", "the"), ("anf", "and"), ("seeyou", "see you"), ("inthe", "in the"), ("thisbis", "this is"), ("seevyou", "see you"), ("iam", "i am"), ("ofthe", "of the"), ("goingbto", "going to"), ("alot", "a lot"), ("thankyou", "thank you")] { expect(a, b) }
for (a, b) in [("ismetyping", "is me typing"), ("onthenotes", "on the notes"), ("notesapp", "notes app"), ("fastonthe", "fast on the")] {
    let g = m.fix(a, taps: [], prev: nil); if g != b { print("  MISS split \(a): \(g ?? "nil")"); bad += 1 }
}
for a in ["verbies", "kubectl", "onomatopoeia", "delulu", "siobhan", "wagwan", "skibidi", "antidisestablish", "mississauga", "chattanooga", "albuquerque", "zelenskyy", "hashtagged", "ibuprofen", "tatooine"] {
    if let g = m.fix(a, taps: [], prev: nil) { print("  MISS split should leave \(a): \(g)"); bad += 1 }
}
print("merged and misspelled")
for (a, b) in [("thsiis", "this is"), ("thsibis", "this is"), ("onbhe", "on the"), ("seeyuo", "see you"), ("whatareypu", "what are you"), ("gointo", "going to"), ("ismettping", "is me typing"), ("canypu", "can you"), ("howmcuh", "how much"), ("iwilk", "i will"), ("tomorrownight", "tomorrow night"), ("onmyqay", "on my way"), ("letmeknoe", "let me know"), ("becauseits", "because it's"), ("thankdfor", "thanks for"), ("autocrretcting", "autocorrecting"), ("misplelled", "misspelled"), ("epecilly", "especially"), ("leaniancy", "leniency")] {
    let g = m.fix(a, taps: [], prev: nil); print("  \(g == b ? "ok  " : "MISS") \(a) -> \(g ?? "(unchanged)")\(g == b ? "" : "  wanted \(b)")", g == b ? "" : m.phrases(WordModel.centerTaps(a), prev: nil).map { "\($0.text) \(String(format: "%.1f/%.1f/%.2f", $0.score, $0.cost, $0.wrong))" })
}
/// Sentences where some spaces never land: 12% missed, 8% hit as a bottom-row letter. How many words come out right?
func merged(_ sigma: Double, new: Bool, seed: UInt64) -> (Double, Double) {
    rng = RNG(s: seed); var words = 0, right = 0, worst = 0.0
    for _ in 0..<3 { for s in text {
        var taps: [Tap] = [], want: [String] = [], prev: String?
        for (k, w) in s.enumerated() {
            want.append(w)
            for ch in w {
                let c = KeyGrid.center(ch)!, x = c.x + gauss() * sigma, y = c.y + gauss() * sigma
                taps.append(Tap(x: x, y: y, typed: TapResolver.letter(x: x, y: y, priors: m.nextLetter(after: String(taps.map(\.typed)), prev: prev))))
            }
            let r = Double.random(in: 0..<1, using: &rng)
            if k < s.count - 1 && r < 0.12 && want.count < 3 { continue }
            if k < s.count - 1 && r < 0.20 && want.count < 3 {
                let x = 4.5 + gauss() * 0.8, y = 2.3 + gauss() * 0.08
                taps.append(Tap(x: x, y: y, typed: TapResolver.letter(x: x, y: y, priors: nil))); continue
            }
            let typed = String(taps.map(\.typed)), a = Date()
            let out = (new ? m.fix(typed, taps: taps, prev: prev) : m.correction(for: typed, taps: taps, prev: prev) ?? m.split(typed, taps: taps)) ?? typed
            worst = max(worst, Date().timeIntervalSince(a) * 1000)
            words += want.count
            let got = out.split(separator: " ").map(String.init)
            if got == want { right += want.count } else { right += Set(got).intersection(want).count }
            prev = want.last; taps = []; want = []
        }
    } }
    return (100 * Double(right) / Double(words), worst)
}
// The other side of being lenient: less common real words and names, typed fairly well, must survive
do {
    let pool = m.words.indices.filter { m.counts[$0] >= 1500 && m.counts[$0] < 25_000 && m.words[$0].count >= 3 && !m.words[$0].contains("'") }
    let odd = ["torvald","brantley","zimmer","kowalski","oaxaca","figma","notion","calloway","pikachu","sriracha","kombucha","ramirez","delgado","tacoma","petrov","nakamura","hendrix","airtag","macbook","thrifted","y2k".filter { $0 != "2" },"grailed","poshmark","vinted"]
    for sg in [0.1, 0.18, 0.26] {
        rng = RNG(s: 77); var n = 0, hurt = 0, ex: [String] = [], n2 = 0, hurt2 = 0
        func type(_ w: String) -> (String, [Tap]) {
            var taps: [Tap] = []
            for ch in w { let c = KeyGrid.center(ch)!, x = c.x + gauss() * sg, y = c.y + gauss() * sg
                taps.append(Tap(x: x, y: y, typed: TapResolver.letter(x: x, y: y, priors: m.nextLetter(after: String(taps.map(\.typed)))))) }
            return (String(taps.map(\.typed)), taps)
        }
        for _ in 0..<1500 { let w = m.words[pool[Int.random(in: 0..<pool.count, using: &rng)]], (t, taps) = type(w)
            if t == w { n += 1; if let f = m.fix(t, taps: taps, prev: nil), f != w { hurt += 1; if ex.count < 12 { ex.append(w + ">" + f) } } } }
        for _ in 0..<15 { for w in odd { let (t, taps) = type(w); if t == w { n2 += 1; if let f = m.fix(t, taps: taps, prev: nil), f != w { hurt2 += 1; if hurt2 % 9 == 1 { ex.append(w + ">" + f) } } } } }
        print(String(format: "KEEP scatter %.2f: typed right but changed: less common words %.1f%%, unknown names %.1f%%", sg, 100 * Double(hurt) / Double(n), 100 * Double(hurt2) / Double(n2)), ex)
    }
}
if CommandLine.arguments.contains("-hard") {
    for sg in [0.35, 0.42, 0.5] {
        rng = RNG(s: 9); var kinds: [String: Int] = [:], n = 0, shown = 0
        for s in text { var prev: String?; for w in s {
            var taps: [Tap] = []
            for ch in w { let c = KeyGrid.center(ch)!, x = c.x + gauss() * sg, y = c.y + gauss() * sg
                taps.append(Tap(x: x, y: y, typed: TapResolver.letter(x: x, y: y, priors: m.nextLetter(after: String(taps.map(\.typed)), prev: prev)))) }
            let typed = String(taps.map(\.typed)), out = m.fix(typed, taps: taps, prev: prev) ?? typed; n += 1
            if out != w {
                let g = m.phrases(taps, prev: prev, limit: 8), at = g.firstIndex { $0.text == w }
                let kind = (out == typed ? (m.count(typed) >= 1500 ? "left: real word" : "left: not a word") : "changed wrongly") + (at == 0 ? ", best guess was right" : at != nil ? ", right one was in the list" : ", right one not found")
                kinds[kind, default: 0] += 1
                if shown < 14 { shown += 1; print("HARD \(sg) \(w): \(typed) -> \(out) [\(kind)]", g.prefix(3).map { "\($0.text) \(String(format: "%.1f/%.1f/%.2f", $0.score, $0.cost, $0.wrong))" }) }
            }
            prev = w
        } }
        print("HARD \(sg): \(n) words", kinds.sorted { $0.value > $1.value })
    }
}
for sg in [0.18, 0.22, 0.26, 0.3, 0.36, 0.42, 0.5] {
    let a = merged(sg, new: false, seed: 31), b = merged(sg, new: true, seed: 31)
    print(String(format: "MERGED scatter %.2f: words right, build 14 %.1f%%, now %.1f%% (slowest %.0f ms)", sg, a.0, b.0, b.1))
}
print("should be left alone")
for w in ["ox", "tv", "uk", "yo", "hm", "eh", "pa", "lol", "idk", "kubectl", "verbies", "depop", "jaylon", "iphone", "wagwan", "npm", "sideload", "brat", "yeet", "cozy", "skibidi", "rizz", "tiktok", "xoxo", "hahaha", "hahah", "lmaoo", "yesss", "nooo", "pls", "thx", "gonna", "finna", "bussin", "asap", "eta", "hmu", "wyd", "wya", "ong", "delulu", "mochi", "zaid", "kaylee", "tesla", "bmw", "ugg", "yeezy", "vscode", "github", "vercel", "cloudflare", "gpt", "soo", "okayy", "heyy", "byee", "brooo", "ily"] { expect(w, nil) }
if CommandLine.arguments.contains("-v") { _ = run(.new, sigma: 0.22, seed: 4242, verbose: true) }

print("slide to type")
for noise in [0.12, 0.2, 0.28] {
    rng = RNG(s: 777); var n = 0, top1 = 0, top3 = 0, worst = 0.0
    for s in text { var prev: String?; for w in s {
        var pts: [(x: Double, y: Double)] = []; var last: Character?
        for ch in w where ch != last { let c = KeyGrid.center(ch)!; pts.append((c.x + gauss() * noise, c.y + gauss() * noise)); last = ch }
        defer { prev = w }
        guard pts.count >= 2, WordModel.length(pts) > 1.2 else { continue }
        // a finger rounds its corners
        var p = WordModel.resample(pts, 60)
        for _ in 0..<3 { for i in 1..<(p.count - 1) { p[i] = ((p[i - 1].x + p[i].x + p[i + 1].x) / 3, (p[i - 1].y + p[i].y + p[i + 1].y) / 3) } }
        let a = Date(); let g = m.decodeSwipe(p, prev: prev); worst = max(worst, Date().timeIntervalSince(a) * 1000)
        n += 1; if g.first == w { top1 += 1 } else if noise == 0.12 { print("  \(w) ->", g) }; if g.prefix(3).contains(w) { top3 += 1 }
    } }
    print(String(format: "  wobble %.2f: right first time %.1f%%, in the first three %.1f%%, slowest %.1f ms", noise, 100 * Double(top1) / Double(n), 100 * Double(top3) / Double(n), worst))
}

// Learning where thumbs land: someone who always hits low and to the right
var off = TouchOffsets()
for _ in 0..<400 { for ch in "thequickbrownfox" { let c = KeyGrid.center(ch)!; off.learn(raw: [(c.x + 0.1 + gauss() * 0.2, c.y + 0.12 + gauss() * 0.2)], word: [ch]) } }
print("learned offsets", off.dx.map { String(format: "%.2f", $0) }, off.dy.map { String(format: "%.2f", $0) })
print("\(bad) of the fixed cases differ")

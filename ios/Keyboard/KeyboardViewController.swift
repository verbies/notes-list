import UIKit

/// Plays the system key click (respects Settings › Sounds › Keyboard Clicks)
final class KeyboardInputView: UIInputView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }
}

final class KeyboardViewController: UIInputViewController, KeysViewDelegate, EmojiPanelDelegate, ClipPanelDelegate {
    enum Mode { case keys, emoji, clips }
    enum Entry { case none, search, clipTitle }

    private let keysView = KeysView()
    private let emojiPanel = EmojiPanel()
    private let clipPanel = ClipPanel()
    private let bar = SuggestionBar()
    private let entryBar = EntryBar()
    private let toast = UILabel()
    private var heightC: NSLayoutConstraint?

    private var mode: Mode = .keys
    private var entry: Entry = .none
    private var entryBack: Mode = .keys
    private var entryText = ""
    private var pendingClip = ""

    private var kbLayer: Layer = .letters
    private var shift: ShiftState = .on
    private var lastShiftTap = Date.distantPast
    private var lastSpace = Date.distantPast
    private var typedInNumbers = false
    private var lastCorrection: (from: String, to: String)?
    private var kb = SharedKB()
    private var clips: [SharedClip] = []
    private var palette = KBPalette.dark
    private var paletteApplied = false
    private let haptic = UIImpactFeedbackGenerator(style: .light)
    private let checker = UITextChecker()
    private lazy var lang: String = {
        let l = UITextChecker.availableLanguages
        return l.contains("en_US") ? "en_US" : (l.first { $0.hasPrefix("en") } ?? l.first ?? "en_US")
    }()

    override func loadView() {
        let v = KeyboardInputView(frame: CGRect(x: 0, y: 0, width: 390, height: 260), inputViewStyle: .keyboard)
        v.allowsSelfSizing = true
        view = v
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.addSubview(bar)
        view.addSubview(entryBar)
        view.addSubview(keysView)
        view.addSubview(emojiPanel)
        view.addSubview(clipPanel)
        keysView.delegate = self
        emojiPanel.delegate = self
        clipPanel.delegate = self
        keysView.globeControl.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        bar.onPick = { [weak self] i in self?.pickSuggestion(i) }
        entryBar.onCancel = { [weak self] in self?.endEntry() }
        entryBar.onPick = { [weak self] e in self?.insertEmoji(e) }

        toast.font = .systemFont(ofSize: 14, weight: .medium)
        toast.textAlignment = .center
        toast.layer.cornerRadius = 15
        toast.layer.cornerCurve = .continuous
        toast.clipsToBounds = true
        toast.alpha = 0
        view.addSubview(toast)

    }

    /// Ask iOS for our height once the view is in its window (a constraint added earlier is ignored)
    private func ensureHeightConstraint() {
        guard heightC == nil else { return }
        let h = view.heightAnchor.constraint(equalToConstant: desiredHeight())
        h.priority = UILayoutPriority(999)
        h.isActive = true
        heightC = h
    }

    /// Touches near the screen edges (q, p, a, shift, delete, the bottom row) are normally held back
    /// while iOS checks for a system swipe. Keyboards that feel instant turn that off.
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        undelayTouches()
        writeStatus()
    }

    private func undelayTouches() {
        var v: UIView? = view
        while let cur = v {
            cur.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false; $0.delaysTouchesEnded = false }
            v = cur.superview
        }
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false; $0.delaysTouchesEnded = false }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        ensureHeightConstraint()
        loadShared()
        mode = .keys
        entry = .none
        kbLayer = (textDocumentProxy.keyboardType ?? .default) == .numbersAndPunctuation ? .numbers : .letters
        haptic.prepare()
        refreshAll()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let h = desiredHeight()
        if abs((heightC?.constant ?? 0) - h) > 0.5 { heightC?.constant = h }
        let sig = "\(view.bounds.size)|\(view.safeAreaInsets.bottom)|\(mode)|\(entry)|\(kbLayer)|\(kb.sugg)|\(needsInputModeSwitchKey)"
        if sig != layoutSig { layoutSig = sig; layoutPanels() }
    }
    private var layoutSig = ""

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        view.setNeedsLayout()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        updateAppearance()
        // Our own keystrokes already refreshed everything; only react to cursor moves and field changes
        if Date().timeIntervalSince(lastOwnEdit) < 0.15 { return }
        autoCap()
        updateReturn()
        updateSuggestions()
        keysView.shift = shift
        keysView.repaint()
    }
    private var lastOwnEdit = Date.distantPast

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        updateAppearance()
    }

    // MARK: Shared data (needs Full Access to read the App Group)

    /// The App Group is readable only with Full Access, and only if the signing certificate kept it
    private var groupOK: Bool { hasFullAccess && SharedStore.container != nil }

    private func loadShared() {
        clipPanel.fullAccess = hasFullAccess
        clipPanel.linked = groupOK
        guard hasFullAccess else { kb = SharedKB(); clips = []; clipPanel.clips = []; return }
        if groupOK {
            kb = SharedStore.read(SharedKB.self, "kb.json") ?? SharedKB()
            clips = SharedStore.read([SharedClip].self, "clips.json") ?? []
        } else {
            // No shared container: keep paste items in the keyboard itself so they still work
            kb = SharedKB()
            clips = (UserDefaults.standard.data(forKey: "localClips")).flatMap { try? JSONDecoder().decode([SharedClip].self, from: $0) } ?? []
        }
        if let look = SharedStore.read(SharedLook.self, "look.json"), let (r, g, b) = hexRGB(look.accent) {
            clipPanel.accent = UIColor(red: r, green: g, blue: b, alpha: 1)
        }
        clipPanel.settings = kb
        clipPanel.clips = clips
    }

    // MARK: Layout

    /// Lets the Notes app show whether the keyboard is connected
    private func writeStatus() {
        guard groupOK else { return }
        let st: [String: Any] = ["fullAccess": hasFullAccess, "at": Date().timeIntervalSince1970 * 1000]
        if let d = try? JSONSerialization.data(withJSONObject: st), let u = SharedStore.url("kbstatus.json") {
            try? d.write(to: u, options: .atomic)
        }
    }

    private func saveClips() {
        if groupOK { SharedStore.write(clips, "clips.json") }
        else { UserDefaults.standard.set(try? JSONEncoder().encode(clips), forKey: "localClips") }
    }

    private var width: CGFloat {
        let w = view.bounds.width
        return w > 100 ? w : (view.window?.windowScene?.screen.bounds.width ?? 390)
    }

    /// The strip at the very bottom (home indicator) that iOS covers
    private var safeBottom: CGFloat { view.safeAreaInsets.bottom }

    private func desiredHeight() -> CGFloat {
        let m = KBMetrics(width: width)
        let content: CGFloat
        switch entry {
        case .search: content = EntryBar.searchHeight + m.height(bar: false)
        case .clipTitle: content = EntryBar.titleHeight + m.height(bar: false)
        case .none: content = mode == .keys ? m.height(bar: kb.sugg) : m.height(bar: true)
        }
        return content + safeBottom
    }

    /// Lays everything out inside the space iOS actually gave us (which can be less than we asked for):
    /// the bottom row always sits just above the home indicator, keys shrink a little if needed,
    /// and the suggestions bar is dropped before anything gets cut off.
    private func layoutPanels() {
        let b = view.bounds
        let area = CGRect(x: 0, y: 0, width: b.width, height: max(0, b.height - safeBottom))
        let showKeys = mode == .keys || entry != .none
        keysView.isHidden = !showKeys
        emojiPanel.isHidden = !(mode == .emoji && entry == .none)
        clipPanel.isHidden = !(mode == .clips && entry == .none)
        entryBar.isHidden = entry == .none

        var m = KBMetrics(width: b.width)
        let bottomPad = KBMetrics.bottomPad
        if entry != .none {
            let eh = entry == .search ? EntryBar.searchHeight : EntryBar.titleHeight
            entryBar.frame = CGRect(x: 0, y: 0, width: b.width, height: eh)
            let kh = max(0, area.height - eh)
            keysView.frame = CGRect(x: 0, y: eh, width: b.width, height: kh)
            m = m.fitted(rows: kh - KBMetrics.topNoBar - bottomPad)
            keysView.top = kh - bottomPad - m.rowsHeight
            bar.isHidden = true
        } else {
            keysView.frame = area
            let wantBar = kb.sugg && showKeys
            let rowsRoom = area.height - bottomPad - (wantBar ? KBMetrics.topWithBar : KBMetrics.topNoBar)
            let showBar = wantBar && rowsRoom >= m.rowsHeight * 0.85
            m = m.fitted(rows: area.height - bottomPad - (showBar ? KBMetrics.topWithBar : KBMetrics.topNoBar))
            keysView.top = area.height - bottomPad - m.rowsHeight
            bar.isHidden = !showBar
            bar.frame = CGRect(x: 0, y: max(0, keysView.top - KBMetrics.topWithBar), width: b.width, height: KBMetrics.barHeight)
        }
        keysView.fit = m
        emojiPanel.frame = area
        clipPanel.frame = area
        keysView.entry = entry != .none
        keysView.showGlobe = needsInputModeSwitchKey && entry == .none
        keysView.layer_ = kbLayer
        keysView.shift = shift
        keysView.reload()
        view.bringSubviewToFront(keysView)
        view.bringSubviewToFront(toast)
        toast.frame = CGRect(x: (b.width - 240) / 2, y: 6, width: 240, height: 30)
    }

    private func refreshAll() {
        updateAppearance()
        autoCap()
        updateReturn()
        updateSuggestions()
        let h = desiredHeight()
        heightC?.constant = h
        layoutSig = ""
        view.setNeedsLayout()
        layoutPanels()
    }

    private func updateAppearance() {
        let ap = textDocumentProxy.keyboardAppearance ?? .default
        let dark = ap == .dark || (ap != .light && traitCollection.userInterfaceStyle == .dark)
        let p = dark ? KBPalette.dark : KBPalette.light
        guard p.dark != palette.dark || !paletteApplied else { return }
        paletteApplied = true
        palette = p
        keysView.palette = p
        emojiPanel.palette = p
        clipPanel.palette = p
        bar.palette = p
        entryBar.palette = p
        toast.backgroundColor = p.popup
        toast.textColor = p.text
        keysView.repaint()
    }

    // MARK: Keys

    func keysFeedback() {
        UIDevice.current.playInputClick()
        if kb.haptic && hasFullAccess { haptic.impactOccurred(intensity: 0.7); haptic.prepare() }
    }

    func keysChar(_ s: String) {
        lastCorrection = nil
        if entry != .none {
            entryText += s
            if shift == .on { shift = .off; keysView.shift = shift; keysView.repaint() }
            updateEntry()
            return
        }
        textDocumentProxy.insertText(s)
        if shift == .on { shift = .off }
        if kbLayer != .letters {
            typedInNumbers = true
            if s == "'" { setLayer(.letters); return }
        }
        afterEdit()
    }

    func keysDelete(count: Int) {
        if entry != .none {
            if !entryText.isEmpty { entryText.removeLast() }
            updateEntry()
            return
        }
        let proxy = textDocumentProxy
        let before = proxy.documentContextBeforeInput ?? ""
        if count == 0, let c = lastCorrection, before.hasSuffix(c.to + " ") {
            // Undo the last autocorrection, like the system keyboard
            for _ in 0..<(c.to.count + 1) { proxy.deleteBackward() }
            proxy.insertText(c.from)
            lastCorrection = nil
            afterEdit()
            return
        }
        lastCorrection = nil
        if count > 12 {
            // Held for a while: delete a word at a time
            var n = 0
            var chars = Array(before)
            while let l = chars.last, l.isWhitespace { chars.removeLast(); n += 1 }
            while let l = chars.last, !l.isWhitespace { chars.removeLast(); n += 1 }
            for _ in 0..<max(1, n) { proxy.deleteBackward() }
        } else {
            proxy.deleteBackward()
        }
        afterEdit()
    }

    func keysSpace() {
        if entry != .none { entryText += " "; updateEntry(); return }
        let proxy = textDocumentProxy
        let before = proxy.documentContextBeforeInput ?? ""
        let now = Date()
        let kt = proxy.keyboardType ?? .default
        if now.timeIntervalSince(lastSpace) < 0.45, before.hasSuffix(" "), let prev = before.dropLast().last,
           prev.isLetter || prev.isNumber, kt != .URL, kt != .emailAddress {
            proxy.deleteBackward()
            proxy.insertText(". ")
            lastSpace = .distantPast
            afterEdit()
            return
        }
        lastSpace = now
        autocorrectWord()
        proxy.insertText(" ")
        if kbLayer != .letters && typedInNumbers { setLayer(.letters); return }
        afterEdit()
    }

    func keysReturn() {
        switch entry {
        case .search: endEntry(); return
        case .clipTitle: saveNewClip(); return
        case .none: break
        }
        autocorrectWord()
        textDocumentProxy.insertText("\n")
        afterEdit()
    }

    func keysShift() {
        let now = Date()
        if shift == .locked { shift = .off }
        else if shift == .on && now.timeIntervalSince(lastShiftTap) < 0.32 { shift = .locked }
        else { shift = shift == .off ? .on : .off }
        lastShiftTap = now
        keysView.shift = shift
        keysView.repaint()
    }

    func keysLayer(_ l: Layer) { setLayer(l) }

    private func setLayer(_ l: Layer) {
        kbLayer = l
        typedInNumbers = false
        if l == .letters { autoCap() }
        keysView.layer_ = l
        keysView.shift = shift
        keysView.reload()
        updateSuggestions()
    }

    func keysEmoji() {
        guard entry == .none else { return }
        mode = .emoji
        emojiPanel.reloadRecents()
        refreshAll()
    }

    func keysClip() {
        guard entry == .none else { return }
        loadShared()
        mode = .clips
        refreshAll()
    }

    func keysTrackpad(_ steps: Int) {
        textDocumentProxy.adjustTextPosition(byCharacterOffset: steps)
    }

    func keysTrackpadActive(_ on: Bool) {
        UIView.animate(withDuration: 0.18) { self.bar.alpha = on ? 0 : 1 }
        if !on { afterEdit() }
    }

    private func afterEdit() {
        lastOwnEdit = Date()
        autoCap()
        updateReturn()
        updateSuggestions()
        keysView.shift = shift
        keysView.repaint()
    }

    // MARK: Capitals and return key

    private func autoCap() {
        if entry == .clipTitle { if entryText.isEmpty && shift != .locked { shift = .on }; return }
        guard entry == .none, shift != .locked else { return }
        let proxy = textDocumentProxy
        let before = proxy.documentContextBeforeInput ?? ""
        var on = false
        switch proxy.autocapitalizationType ?? .sentences {
        case .none: on = false
        case .allCharacters: on = true
        case .words: on = before.isEmpty || (before.last?.isWhitespace ?? true)
        default:
            let trimmed = before.trimmingCharacters(in: .whitespaces)
            if before.isEmpty || before.hasSuffix("\n") || trimmed.isEmpty { on = true }
            else if before.hasSuffix(" "), let l = trimmed.last, ".!?".contains(l) { on = true }
        }
        shift = on ? .on : .off
    }

    private func updateReturn() {
        switch entry {
        case .search:
            keysView.returnTitle = "done"; keysView.returnBlue = false; keysView.returnDimmed = false
        case .clipTitle:
            keysView.returnTitle = "save"; keysView.returnBlue = true; keysView.returnDimmed = false
        case .none:
            let proxy = textDocumentProxy
            var t: String? = nil, blue = false
            switch proxy.returnKeyType ?? .default {
            case .go: t = "go"; blue = true
            case .google, .yahoo, .search: t = "search"; blue = true
            case .join: t = "join"; blue = true
            case .next: t = "next"
            case .route: t = "route"; blue = true
            case .send: t = "send"; blue = true
            case .done: t = "done"; blue = true
            case .continue: t = "continue"; blue = true
            case .emergencyCall: t = "Emergency"
            default: t = nil
            }
            keysView.returnTitle = t
            keysView.returnBlue = blue
            keysView.returnDimmed = (proxy.enablesReturnKeyAutomatically ?? false) && !proxy.hasText
        }
    }

    // MARK: Suggestions and light autocorrect

    private static let contractions: [String: String] = [
        "i": "I", "im": "I'm", "ive": "I've", "id": "", "ill": "",
        "dont": "don't", "didnt": "didn't", "doesnt": "doesn't", "isnt": "isn't", "wasnt": "wasn't",
        "arent": "aren't", "werent": "weren't", "havent": "haven't", "hasnt": "hasn't", "hadnt": "hadn't",
        "couldnt": "couldn't", "wouldnt": "wouldn't", "shouldnt": "shouldn't", "cant": "can't", "wont": "won't",
        "youre": "you're", "theyre": "they're", "thats": "that's", "whats": "what's", "theres": "there's",
        "youve": "you've", "weve": "we've", "theyve": "they've", "youll": "you'll", "theyll": "they'll",
        "itll": "it'll", "shes": "she's", "hes": "he's", "lets": "", "i'm": "I'm", "i'll": "I'll", "i'd": "I'd", "i've": "I've",
    ]

    private func currentWord() -> String {
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        var w = ""
        for ch in before.reversed() {
            if ch.isLetter || ch == "'" || ch == "’" { w.insert(ch, at: w.startIndex) } else { break }
        }
        return w
    }

    private func matchCase(_ s: String, like w: String) -> String {
        guard let f = w.first else { return s }
        if w.count > 1 && w == w.uppercased() && w != w.lowercased() { return s.uppercased() }
        if f.isUppercase, let sf = s.first, sf.isLowercase { return sf.uppercased() + s.dropFirst() }
        return s
    }

    private var autocorrectAllowed: Bool {
        let p = textDocumentProxy
        let kt = p.keyboardType ?? .default
        return (p.autocorrectionType ?? .default) != .no && kt != .URL && kt != .emailAddress && kt != .webSearch && kt != .twitter
            && kbLayer == .letters
    }

    /// Contractions are instant; spelling fixes come from the background check made while you typed the word,
    /// so pressing space never waits on the spell checker.
    private func correction(for w: String) -> String? {
        guard autocorrectAllowed, !w.isEmpty else { return nil }
        if let c = Self.contractions[w.lowercased()] { return c.isEmpty ? nil : matchCase(c, like: w == "i" ? "I" : w) }
        return fixCache.word == w ? fixCache.fix : nil
    }

    private func autocorrectWord() {
        let w = currentWord()
        guard let f = correction(for: w), f != w else { return }
        for _ in 0..<w.count { textDocumentProxy.deleteBackward() }
        textDocumentProxy.insertText(f)
        lastCorrection = (w, f)
    }

    private var barItems: [String] = []
    private var fixCache: (word: String, fix: String?) = ("", nil)
    private var suggGen = 0
    private var suggWork: DispatchWorkItem?
    private let suggQueue = DispatchQueue(label: "notes.keyboard.suggest", qos: .userInitiated)

    private func updateSuggestions() {
        let showBar = kb.sugg && entry == .none && mode == .keys
        let w = (entry == .none && mode == .keys) ? currentWord() : ""
        suggGen += 1
        let gen = suggGen
        suggWork?.cancel()
        if w.isEmpty {
            if showBar {
                barItems = shift == .on && kbLayer == .letters ? ["I", "The", "I'm"] : ["", "", ""]
                bar.set(barItems, literal: false, highlight: nil)
            }
            return
        }
        let allowFix = autocorrectAllowed && Self.contractions[w.lowercased()] == nil
        let lang = self.lang, ck = checker
        let work = DispatchWorkItem { [weak self] in
            let range = NSRange(location: 0, length: (w as NSString).length)
            let miss = ck.rangeOfMisspelledWord(in: w, range: range, startingAt: 0, wrap: false, language: lang).location != NSNotFound
            let guesses = miss ? (ck.guesses(forWordRange: range, in: w, language: lang) ?? []) : []
            let completions = showBar ? Array((ck.completions(forPartialWordRange: range, in: w, language: lang) ?? []).prefix(6)) : []
            var fix: String? = nil
            if allowFix, w.count >= 4, miss, let g = guesses.first,
               editDistance(w.lowercased(), g.lowercased()) == 1, g.lowercased().first == w.lowercased().first { fix = g }
            DispatchQueue.main.async {
                guard let self, gen == self.suggGen else { return }
                self.fixCache = (w, fix.map { self.matchCase($0, like: w) })
                guard showBar else { return }
                var cands: [String] = []
                if let f = self.correction(for: w) { cands.append(f) }
                cands += guesses + completions
                var seen = Set<String>([w.lowercased()])
                let unique = cands.map { self.matchCase($0, like: w) }.filter { seen.insert($0.lowercased()).inserted }
                self.barItems = [w] + Array(unique.prefix(2))
                while self.barItems.count < 3 { self.barItems.append("") }
                let f = self.correction(for: w)
                self.bar.set(self.barItems, literal: true, highlight: f != nil && f != w ? 1 : nil)
            }
        }
        suggWork = work
        suggQueue.asyncAfter(deadline: .now() + 0.03, execute: work)
    }

    private func pickSuggestion(_ i: Int) {
        guard i < barItems.count, !barItems[i].isEmpty else { return }
        keysFeedback()
        let w = currentWord()
        let proxy = textDocumentProxy
        if bar.literal && i == 0 {
            proxy.insertText(" ")
        } else {
            for _ in 0..<w.count { proxy.deleteBackward() }
            proxy.insertText(barItems[i] + " ")
        }
        lastCorrection = nil
        lastSpace = Date()
        afterEdit()
    }

    // MARK: Emoji

    func emojiPicked(_ e: String) { insertEmoji(e) }

    private func insertEmoji(_ e: String) {
        textDocumentProxy.insertText(e)
        EmojiMemory.use(e)
        keysFeedback()
    }

    func emojiDelete(repeating: Bool) { textDocumentProxy.deleteBackward(); keysFeedback() }
    func emojiABC() { mode = .keys; refreshAll() }
    func panelFeedback() { keysFeedback() }

    func emojiSearch() {
        entry = .search
        entryBack = .emoji
        entryText = ""
        kbLayer = .letters
        shift = .off
        updateEntry()
        refreshAll()
    }

    // MARK: Paste items

    func clipUse(_ c: SharedClip, copy: Bool) {
        if copy {
            UIPasteboard.general.string = c.text
            showToast("Copied “\(c.title)”")
        } else {
            // insertText keeps every line break and space exactly as saved
            textDocumentProxy.insertText(c.text)
            mode = .keys
            refreshAll()
        }
    }

    func clipDelete(_ c: SharedClip) {
        clips.removeAll { $0.id == c.id }
        saveClips()
        if groupOK { SharedStore.addOp(["op": "clipDel", "id": c.id]) }
        clipPanel.clips = clips
        showToast("Deleted “\(c.title)”")
    }

    func clipNew() {
        guard hasFullAccess else { showToast("Turn on Allow Full Access first"); return }
        let s = UIPasteboard.general.string ?? ""
        guard !s.isEmpty else { showToast("Copy some text first, then tap ＋ New"); return }
        pendingClip = s
        entry = .clipTitle
        entryBack = .clips
        entryText = ""
        kbLayer = .letters
        shift = .on
        updateEntry()
        refreshAll()
    }

    func clipABC() { mode = .keys; refreshAll() }
    func clipBackspace(repeating: Bool) { textDocumentProxy.deleteBackward(); keysFeedback() }

    private func saveNewClip() {
        var title = entryText.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty {
            title = pendingClip.split(whereSeparator: { $0.isWhitespace }).prefix(3).joined(separator: " ")
            if title.count > 24 { title = String(title.prefix(24)) + "…" }
        }
        let c = SharedClip(id: "k" + UUID().uuidString.prefix(12), title: title, text: pendingClip)
        clips.append(c)
        saveClips()
        if groupOK { SharedStore.addOp(["op": "clipAdd", "clip": ["id": c.id, "title": c.title, "text": c.text]]) }
        clipPanel.clips = clips
        endEntry()
        showToast("Saved “\(title)”")
    }

    // MARK: The keyboard's own text field (emoji search, naming a paste item)

    private func updateEntry() {
        switch entry {
        case .search:
            let found = EmojiData.shared.search(entryText).map { $0.skins == nil ? $0.e : EmojiMemory.skin(for: $0.e) }
            entryBar.configure(icon: "magnifyingglass", text: entryText, placeholder: "Search Emoji", note: nil,
                               results: entryText.isEmpty ? EmojiMemory.recents : found)
        case .clipTitle:
            let first = pendingClip.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
            let lines = pendingClip.components(separatedBy: "\n").count
            entryBar.configure(icon: "tag", text: entryText, placeholder: "Name this paste",
                               note: "Pastes: " + first + (lines > 1 ? "  · \(lines) lines" : ""), results: nil)
        case .none: break
        }
        updateReturn()
        keysView.repaint()
    }

    private func endEntry() {
        entry = .none
        mode = entryBack
        entryText = ""
        if mode == .emoji { emojiPanel.reloadRecents() }
        refreshAll()
    }

    private func showToast(_ s: String) {
        toast.text = s
        let w = min(view.bounds.width - 32, (s as NSString).size(withAttributes: [.font: toast.font!]).width + 32)
        toast.frame = CGRect(x: (view.bounds.width - w) / 2, y: 6, width: w, height: 30)
        view.bringSubviewToFront(toast)
        UIView.animate(withDuration: 0.15) { self.toast.alpha = 1 }
        UIView.animate(withDuration: 0.25, delay: 1.4, options: []) { self.toast.alpha = 0 }
    }
}

/// Levenshtein distance, for deciding when a correction is safe
func editDistance(_ a: String, _ b: String) -> Int {
    let x = Array(a), y = Array(b)
    if x.isEmpty { return y.count }
    if y.isEmpty { return x.count }
    var prev = Array(0...y.count)
    for i in 1...x.count {
        var cur = [i] + Array(repeating: 0, count: y.count)
        for j in 1...y.count {
            cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
        }
        prev = cur
    }
    return prev[y.count]
}

// MARK: Suggestions bar (three slots, thin dividers, like the system one)

final class SuggestionBar: UIView {
    var onPick: ((Int) -> Void)?
    var palette = KBPalette.dark { didSet { paint() } }
    private(set) var literal = false
    private var buttons: [UIButton] = []
    private var dividers: [UIView] = []
    private let chip = UIView()
    private var hl: Int?

    override init(frame: CGRect) {
        super.init(frame: frame)
        chip.layer.cornerRadius = 8
        chip.layer.cornerCurve = .continuous
        addSubview(chip)
        for i in 0..<3 {
            let b = UIButton(type: .custom)
            b.tag = i
            b.titleLabel?.font = .systemFont(ofSize: 17.5)
            b.titleLabel?.lineBreakMode = .byTruncatingMiddle
            b.addTarget(self, action: #selector(tap(_:)), for: .touchUpInside)
            addSubview(b)
            buttons.append(b)
        }
        for _ in 0..<2 { let d = UIView(); addSubview(d); dividers.append(d) }
        paint()
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(_ items: [String], literal: Bool, highlight: Int?) {
        self.literal = literal
        hl = highlight
        for (i, b) in buttons.enumerated() {
            let t = i < items.count ? items[i] : ""
            b.setTitle(literal && i == 0 && !t.isEmpty ? "“\(t)”" : t, for: .normal)
        }
        paint()
        setNeedsLayout()
    }

    private func paint() {
        for (i, b) in buttons.enumerated() { b.setTitleColor(hl == i ? palette.text : palette.sub, for: .normal) }
        dividers.forEach { $0.backgroundColor = palette.divider }
        chip.backgroundColor = palette.panelChip
        chip.isHidden = hl == nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width / 3, h = bounds.height
        for (i, b) in buttons.enumerated() { b.frame = CGRect(x: CGFloat(i) * w + 4, y: 0, width: w - 8, height: h) }
        for (i, d) in dividers.enumerated() { d.frame = CGRect(x: CGFloat(i + 1) * w, y: 10, width: 1 / UIScreen.main.scale * 2, height: h - 20) }
        if let hl { chip.frame = CGRect(x: CGFloat(hl) * w + 6, y: 5, width: w - 12, height: h - 10) }
    }

    @objc private func tap(_ b: UIButton) { onPick?(b.tag) }
}

// MARK: Field shown above the keys while typing an emoji search or a paste item's name

final class EntryBar: UIView {
    static let searchHeight: CGFloat = 96
    static let titleHeight: CGFloat = 76

    var onCancel: (() -> Void)?
    var onPick: ((String) -> Void)?
    var palette = KBPalette.dark { didSet { paint() } }

    private let field = UIView()
    private let icon = UIImageView()
    private let label = UILabel()
    private let caret = UIView()
    private let cancel = UIButton(type: .system)
    private let note = UILabel()
    private let results = UIScrollView()
    private var placeholder = ""
    private var text = ""
    private var resultItems: [String]?

    override init(frame: CGRect) {
        super.init(frame: frame)
        field.layer.cornerRadius = 18
        field.layer.cornerCurve = .continuous
        addSubview(field)
        icon.contentMode = .center
        field.addSubview(icon)
        label.font = .systemFont(ofSize: 17)
        field.addSubview(label)
        field.addSubview(caret)
        let blink = CABasicAnimation(keyPath: "opacity")
        blink.fromValue = 1; blink.toValue = 0; blink.duration = 0.55
        blink.autoreverses = true; blink.repeatCount = .infinity
        blink.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        caret.layer.add(blink, forKey: "blink")
        caret.layer.cornerRadius = 1
        cancel.setImage(UIImage(systemName: "xmark.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20)), for: .normal)
        cancel.addTarget(self, action: #selector(tapCancel), for: .touchUpInside)
        addSubview(cancel)
        note.font = .systemFont(ofSize: 13)
        note.lineBreakMode = .byTruncatingTail
        addSubview(note)
        results.showsHorizontalScrollIndicator = false
        addSubview(results)
        paint()
    }
    required init?(coder: NSCoder) { fatalError() }

    func configure(icon name: String, text: String, placeholder: String, note: String?, results items: [String]?) {
        icon.image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium))
        self.text = text
        self.placeholder = placeholder
        self.note.text = note
        self.note.isHidden = note == nil
        resultItems = items
        results.isHidden = items == nil
        results.subviews.forEach { $0.removeFromSuperview() }
        if let items {
            var x: CGFloat = 8
            for e in items {
                let b = UIButton(type: .custom)
                b.setTitle(e, for: .normal)
                b.titleLabel?.font = .systemFont(ofSize: 30)
                b.frame = CGRect(x: x, y: 0, width: 44, height: 44)
                b.addAction(UIAction { [weak self] _ in self?.onPick?(e) }, for: .touchUpInside)
                results.addSubview(b)
                x += 44
            }
            results.contentSize = CGSize(width: x + 8, height: 44)
            results.contentOffset = .zero
        }
        paint()
        setNeedsLayout()
    }

    private func paint() {
        field.backgroundColor = palette.panelChip
        icon.tintColor = palette.sub
        label.text = text.isEmpty ? placeholder : text
        label.textColor = text.isEmpty ? palette.sub : palette.text
        caret.backgroundColor = palette.blue
        cancel.tintColor = palette.sub
        note.textColor = palette.sub
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, side: CGFloat = w >= 700 ? 16 : 8
        cancel.frame = CGRect(x: w - side - 36, y: 6, width: 36, height: 36)
        field.frame = CGRect(x: side, y: 6, width: cancel.frame.minX - side - 4, height: 36)
        icon.frame = CGRect(x: 6, y: 0, width: 26, height: 36)
        let maxW = field.bounds.width - 44
        let tw = min(maxW, text.isEmpty ? 0 : ceil((text as NSString).size(withAttributes: [.font: label.font!]).width))
        label.frame = CGRect(x: 34, y: 0, width: maxW, height: 36)
        caret.frame = CGRect(x: 34 + tw + 1, y: 8, width: 2, height: 20)
        note.frame = CGRect(x: side + 6, y: 46, width: w - 2 * side - 12, height: 22)
        results.frame = CGRect(x: 0, y: 46, width: w, height: 44)
    }

    @objc private func tapCancel() { onCancel?() }
}

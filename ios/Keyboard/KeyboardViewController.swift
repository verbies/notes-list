import UIKit
import AudioToolbox

/// Plays the system key click (respects Settings › Sounds › Keyboard Clicks)
final class KeyboardInputView: UIInputView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }
}

final class KeyboardViewController: UIInputViewController, KeysViewDelegate, EmojiPanelDelegate, ClipPanelDelegate {
    enum Mode { case keys, emoji, clips, settings }
    enum Entry { case none, search, clipTitle, clipText }
    enum ClipFlow { case fromClipboard, typed, rename, editText }

    private let bgView = UIView()
    private let keysView = KeysView()
    private let emojiPanel = EmojiPanel()
    private let clipPanel = ClipPanel()
    private let settingsPanel = SettingsPanel()
    private let bar = SuggestionBar()
    private let entryBar = EntryBar()
    private let toast = UILabel()
    private var heightC: NSLayoutConstraint?

    private var mode: Mode = .keys
    private var entry: Entry = .none
    private var entryBack: Mode = .keys
    private var entryText = ""
    private var clipFlow: ClipFlow = .fromClipboard
    private var clipEditing: SharedClip?
    private var pendingTitle = ""
    private var pendingClip = ""

    private var kbLayer: Layer = .letters
    private var shift: ShiftState = .on
    private var lastShiftTap = Date.distantPast
    private var lastSpace = Date.distantPast
    private var typedInNumbers = false
    /// `end`: what was typed right after it
    private struct Correction { var from: String; var to: String; var end = "" }
    private var lastCorrection: Correction?
    private var prefs = KBPrefs.load()
    private var kb: SharedKB { prefs.kb }
    private var clips: [SharedClip] = []
    private var palette = KBPalette.dark
    private var paletteGen = 0
    private var lastAppearance: Bool?
    private let checker = UITextChecker()
    private lazy var lang: String = {
        let l = UITextChecker.availableLanguages
        return l.contains("en_US") ? "en_US" : (l.first { $0.hasPrefix("en") } ?? l.first ?? "en_US")
    }()

    override func loadView() {
        let v = KeyboardInputView(frame: CGRect(x: 0, y: 0, width: 390, height: 300), inputViewStyle: .keyboard)
        v.allowsSelfSizing = true
        view = v
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        WordModel.shared.loadInBackground()
        loadLexicon()
        bgView.isUserInteractionEnabled = false
        bgView.layer.cornerRadius = 28
        bgView.layer.cornerCurve = .continuous
        view.addSubview(bgView)
        view.addSubview(bar)
        view.addSubview(entryBar)
        view.addSubview(keysView)
        view.addSubview(emojiPanel)
        view.addSubview(clipPanel)
        view.addSubview(settingsPanel)
        keysView.delegate = self
        emojiPanel.delegate = self
        clipPanel.delegate = self
        bar.onPick = { [weak self] i in self?.pickSuggestion(i) }
        entryBar.onCancel = { [weak self] in self?.endEntry() }
        entryBar.onPick = { [weak self] e in self?.insertEmoji(e) }
        entryBar.onSave = { [weak self] in self?.saveEntry() }
        settingsPanel.onBack = { [weak self] in self?.mode = .clips; self?.refreshAll() }
        settingsPanel.onChange = { [weak self] p in self?.applyPrefs(p) }
        settingsPanel.onReport = { [weak self] in self?.copyReport() }
        settingsPanel.onExport = { [weak self] in self?.exportPastes() }
        settingsPanel.onImport = { [weak self] in self?.importPastes() }

        toast.font = .systemFont(ofSize: 14, weight: .medium)
        toast.textAlignment = .center
        toast.layer.cornerRadius = 15
        toast.layer.cornerCurve = .continuous
        toast.clipsToBounds = true
        toast.alpha = 0
        view.addSubview(toast)
        if let d = UserDefaults.standard.data(forKey: "touchOffsets"), let o = try? JSONDecoder().decode(TouchOffsets.self, from: d) { offsets = o }
    }

    /// Ask iOS for our height once the view is in its window (a constraint added earlier is ignored)
    private func ensureHeightConstraint() {
        guard heightC == nil else { return }
        let h = view.heightAnchor.constraint(equalToConstant: desiredHeight())
        h.priority = UILayoutPriority(999)
        h.isActive = true
        heightC = h
    }

    /// Touches near the screen edges are normally held back while iOS checks for a system swipe
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        prefs = KBPrefs.load()
        ensureHeightConstraint()
        loadClips()
        mode = .keys
        entry = .none
        resync()
        readField()
        kbLayer = startsWithNumbers ? .numbers : .letters
        refreshAll()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
        #if EXT
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in
            // The test app can't see inside the real keyboard, so the keyboard types out where its keys are
            var m: [String: [Double]] = [:]
            for d in keysView.keys {
                let f = keysView.convert(d.frame, to: view)
                if case .char(let s) = d.kind { m[s] = [f.midX, f.midY] } else if d.kind == .space { m["space"] = [f.midX, f.midY] }
            }
            m["view"] = [view.bounds.width, view.bounds.height]
            var up: [String] = []
            var v: UIView? = keysView
            while let c = v { up.append("\(type(of: c)) multi=\(c.isMultipleTouchEnabled) excl=\(c.isExclusiveTouch) [\((c.gestureRecognizers ?? []).map { "\(type(of: $0)) began=\($0.delaysTouchesBegan) ended=\($0.delaysTouchesEnded) cancels=\($0.cancelsTouchesInView) \(($0 as? UITapGestureRecognizer).map { "taps\($0.numberOfTapsRequired) touches\($0.numberOfTouchesRequired)" } ?? ($0 as? UIPanGestureRecognizer).map { "min\($0.minimumNumberOfTouches) max\($0.maximumNumberOfTouches)" } ?? "") on=\($0.isEnabled)" }.joined(separator: ", "))]"); v = c.superview }
            let j = (try? JSONSerialization.data(withJSONObject: m)).map { String(decoding: $0, as: UTF8.self) } ?? ""
            textDocumentProxy.insertText("<MAP>\(j)<UP>\(up.joined(separator: " > "))<END>")
            TouchLog.clear()
            Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
                guard let self, let l = TouchLog.entries.last, CACurrentMediaTime() - l.at > 2 else { return }
                self.textDocumentProxy.insertText("<LOG>" + TouchLog.text() + "<END>")
                TouchLog.clear()
            }
        }
        #endif
        keysView.undelaySystemTouches()
        writeStatus()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let h = desiredHeight()
        if abs((heightC?.constant ?? 0) - h) > 0.5 { heightC?.constant = h }
        let sig = "\(view.bounds.size)|\(hostInset)|\(mode)|\(entry)|\(kbLayer)|\(kb.sugg)|\(needsInputModeSwitchKey)|\(paletteGen)|\(prefs.theme.hand)|\(field)"
        if sig != layoutSig { layoutSig = sig; layoutPanels() }
        keysView.undelaySystemTouches()
    }
    private var layoutSig = ""

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        view.setNeedsLayout()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        updateAppearance()
        // iOS reports our own keystrokes back a moment later; only react to cursor moves and field changes
        if ownEditIsRecent { return }
        resync()
        lastSwipe = nil
        autoSpace = false
        let f = field
        readField()
        if f != field { view.setNeedsLayout() }
        autoCap()
        updateReturn()
        updateSuggestions()
        keysView.shift = shift
        keysView.repaint()
    }

    // MARK: What's before the cursor
    //
    // iOS hands a keyboard the text around the cursor a little late. While you type quickly it's missing your last
    // letters, which used to throw off the key targets, capitals and autocorrect. So the keyboard keeps its own copy,
    // updated with every key, and only takes iOS's version once you've paused.

    private var mirror: String?
    private var ownEditIsRecent: Bool { Date().timeIntervalSince(lastOwnEdit) < 0.6 }

    private func contextBefore() -> String {
        if let m = mirror, ownEditIsRecent { return m }
        let t = textDocumentProxy.documentContextBeforeInput ?? ""
        if t != mirror { mirror = t; priorCache = nil }
        return t
    }

    private func resync() {
        mirror = nil
        wordTaps = []
        priorCache = nil
        lastOwnEdit = .distantPast
    }

    private func insert(_ s: String) {
        let c = contextBefore()
        textDocumentProxy.insertText(s)
        mirror = String((c + s).suffix(400))
        lastOwnEdit = Date()
        priorCache = nil
    }

    private func delete(_ n: Int) {
        guard n > 0 else { return }
        var c = contextBefore()
        for _ in 0..<n { textDocumentProxy.deleteBackward() }
        c.removeLast(min(n, c.count))
        mirror = c
        lastOwnEdit = Date()
        priorCache = nil
    }

    private var hasSelection: Bool { !ownEditIsRecent && !(textDocumentProxy.selectedText ?? "").isEmpty }

    /// Where each letter of the current word was tapped
    private var wordTaps: [KeyTap] = []
    /// Those taps, when they still line up with the word (they don't if you've edited it or moved the cursor)
    private func taps(for w: String) -> [KeyTap] {
        let l = Array(w.lowercased())
        guard wordTaps.count == l.count, zip(wordTaps, l).allSatisfy({ $0.tap.typed == $1 }) else { return [] }
        return wordTaps
    }
    private var offsets = TouchOffsets()
    private var learnedWords = 0
    private func learnTouch(_ taps: [KeyTap], word: String) {
        let l = Array(word.lowercased())
        guard prefs.theme.learnTouch, taps.count == l.count, !taps.isEmpty else { return }
        offsets.learn(raw: taps.map { ($0.rawX, $0.rawY) }, word: l)
        keysView.offsets = offsets
        learnedWords += 1
        if learnedWords % 20 == 0 { saveOffsets() }
    }
    private func saveOffsets() { UserDefaults.standard.set(try? JSONEncoder().encode(offsets), forKey: "touchOffsets") }

    /// The bottom row and starting layer follow the field, like the system keyboard
    private var field: FieldKind = .text
    private var startsWithNumbers = false
    private func readField() {
        startsWithNumbers = false
        switch textDocumentProxy.keyboardType ?? .default {
        case .emailAddress: field = .email
        case .URL: field = .url
        case .webSearch: field = .web
        case .numbersAndPunctuation, .numberPad, .decimalPad, .asciiCapableNumberPad: field = .text; startsWithNumbers = true
        default: field = .text
        }
    }

    private var lastOwnEdit = Date.distantPast

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        updateAppearance()
    }

    // MARK: Paste items and settings, kept in the keyboard (shared with the app only when the certificate allows it)

    private var groupOK: Bool { hasFullAccess && SharedStore.container != nil }

    private func loadClips() {
        clipPanel.fullAccess = hasFullAccess
        var local = (UserDefaults.standard.data(forKey: "localClips")).flatMap { try? JSONDecoder().decode([SharedClip].self, from: $0) } ?? []
        if groupOK, let shared = SharedStore.read([SharedClip].self, "clips.json") {
            // Items from the app, plus any made here that the app hasn't picked up yet
            let ids = Set(shared.map(\.id))
            local = shared + local.filter { !ids.contains($0.id) }
        }
        clips = local
        clipPanel.clips = clips
        clipPanel.settings = kb
        clipPanel.accent = palette.blue
    }

    private func saveClips() {
        UserDefaults.standard.set(try? JSONEncoder().encode(clips), forKey: "localClips")
        if groupOK { SharedStore.write(clips, "clips.json") }
        clipPanel.clips = clips
    }

    /// Lets the Notes app show whether the keyboard is connected
    private func writeStatus() {
        guard groupOK else { return }
        let st: [String: Any] = ["fullAccess": hasFullAccess, "at": Date().timeIntervalSince1970 * 1000]
        if let d = try? JSONSerialization.data(withJSONObject: st), let u = SharedStore.url("kbstatus.json") {
            try? d.write(to: u, options: .atomic)
        }
    }

    private func applyPrefs(_ p: KBPrefs) {
        prefs = p
        lastAppearance = nil
        updateAppearance()
        clipPanel.settings = kb
        refreshAll()
    }

    // MARK: Layout

    private var width: CGFloat {
        let w = view.bounds.width
        return w > 100 ? w : (view.window?.windowScene?.screen.bounds.width ?? 390) - 14
    }

    /// Space below the bottom row. Where iOS draws no switcher strip under the keyboard (iPhone Duo, iPad),
    /// the system keyboard leaves 39 pt above the home indicator; we leave the same.
    /// (iOS already keeps a 32 pt strip under third-party keyboards on iPhone Duo; adding the full 39 pt
    /// on top of it lifted every key 32 pt. Apple's bottom row sits 39 pt up: 32 from iOS + 7 from us.)
    private var reserve: CGFloat { needsInputModeSwitchKey ? 7 : 4 }

    /// How far iOS insets our view from the screen's left edge (7 pt each side on iPhone Duo)
    private var hostInset: CGFloat {
        let w = view.bounds.width
        guard w > 100 else { return 0 }
        if let win = view.window, win.bounds.width > w + 1 {
            return max(0, min(24, view.convert(view.bounds, to: win).minX))
        }
        let sw = view.window?.windowScene?.screen.bounds.width ?? w
        return sw > w + 1 ? max(0, min(24, (sw - w) / 2)) : 0
    }
    private var fullWidth: CGFloat { width + 2 * hostInset }

    /// One-handed typing: how much narrower the keys get
    private var handGap: CGFloat { prefs.theme.hand != "off" && fullWidth < 700 && entry == .none ? 68 : 0 }

    /// The system emoji keyboard is 42 pt taller than the letters
    static let emojiContent: CGFloat = 305

    private func entryHeight(_ e: Entry) -> CGFloat {
        switch e {
        case .search: return EntryBar.searchHeight
        case .clipTitle: return EntryBar.titleHeight
        case .clipText: return EntryBar.textHeight
        case .none: return 0
        }
    }

    private func desiredHeight() -> CGFloat {
        let m = KBMetrics(width: fullWidth)
        let content: CGFloat
        if entry != .none { content = entryHeight(entry) + m.content(bar: false) }
        else if mode == .keys { content = m.content(bar: kb.sugg) }
        else if mode == .emoji { content = Self.emojiContent }
        else { content = m.content(bar: true) }
        return content + reserve
    }

    /// Rows sit exactly where the system keyboard puts them (first row 50 pt from the top with the
    /// suggestions bar). Only if iOS gives us less room than asked do keys get a little shorter.
    private func layoutPanels() {
        let b = view.bounds
        bgView.frame = b
        let area = CGRect(x: 0, y: 0, width: b.width, height: max(0, b.height - reserve))
        let showKeys = mode == .keys || entry != .none
        keysView.isHidden = !showKeys
        emojiPanel.isHidden = !(mode == .emoji && entry == .none)
        clipPanel.isHidden = !(mode == .clips && entry == .none)
        settingsPanel.isHidden = !(mode == .settings && entry == .none)
        entryBar.isHidden = entry == .none

        let inset = hostInset
        var m = KBMetrics(width: b.width + 2 * inset)
        let full = m, hg = handGap
        if hg > 0 {
            m = KBMetrics(width: full.width - hg)
            m.keyH = full.keyH; m.gapV = full.gapV          // narrower, not shorter
        }
        keysView.xShift = -inset + (prefs.theme.hand == "right" ? hg : 0)
        keysView.hand = hg > 0 ? prefs.theme.hand : "off"
        keysView.field = entry == .none ? field : .text
        keysView.swipeOn = prefs.theme.swipe
        keysView.offsets = prefs.theme.learnTouch ? offsets : nil
        bar.fullW = b.width + 2 * inset
        bar.insetX = inset
        emojiPanel.insetX = inset
        if entry != .none {
            let eh = entryHeight(entry)
            entryBar.frame = CGRect(x: 0, y: 0, width: b.width, height: eh)
            keysView.frame = CGRect(x: 0, y: eh, width: b.width, height: max(0, b.height - eh))
            m = m.fitted(rows: area.height - eh - KBMetrics.topNoBar)
            keysView.top = KBMetrics.topNoBar
            bar.isHidden = true
        } else {
            keysView.frame = b
            let top = kb.sugg ? KBMetrics.topWithBar : KBMetrics.topNoBar
            m = m.fitted(rows: area.height - top)
            keysView.top = top
            bar.isHidden = !(showKeys && kb.sugg)
            bar.frame = CGRect(x: 0, y: 0, width: b.width, height: KBMetrics.barHeight)
        }
        keysView.fit = m
        keysView.handStrip = hg > 0
            ? CGRect(x: prefs.theme.hand == "right" ? 0 : b.width - hg + inset, y: keysView.top, width: hg - inset, height: m.rowsHeight) : .zero
        emojiPanel.frame = area
        clipPanel.frame = area
        settingsPanel.frame = area
        keysView.entry = entry != .none
        keysView.layer_ = kbLayer
        keysView.shift = shift
        keysView.lowercaseKeys = prefs.theme.lowercase
        keysView.reload()
        view.bringSubviewToFront(keysView)
        view.bringSubviewToFront(toast)
    }

    private func refreshAll() {
        updateAppearance()
        autoCap()
        updateReturn()
        updateSuggestions()
        heightC?.constant = desiredHeight()
        layoutSig = ""
        view.setNeedsLayout()
        layoutPanels()
    }

    private func updateAppearance() {
        let ap = textDocumentProxy.keyboardAppearance ?? .default
        let dark = ap == .dark || (ap != .light && traitCollection.userInterfaceStyle == .dark)
        guard dark != lastAppearance else { return }
        lastAppearance = dark
        paletteGen += 1
        var p = KBPalette.make(prefs.theme, systemDark: dark)
        p.gen = paletteGen
        palette = p
        bgView.backgroundColor = p.background ?? .clear
        keysView.palette = p
        emojiPanel.palette = p
        clipPanel.palette = p
        clipPanel.accent = p.blue
        settingsPanel.palette = p
        settingsPanel.prefs = prefs
        bar.palette = p
        entryBar.palette = p
        toast.backgroundColor = p.popup
        toast.textColor = p.text
        keysView.repaint()
    }

    // MARK: Keys

    private let soundQueue = DispatchQueue(label: "notes.keyboard.click", qos: .userInteractive)
    func keysFeedback() {
        guard prefs.theme.sound else { return }
        // The click plays off the main thread, so it can never hold up the next key
        if hasFullAccess { soundQueue.async { AudioServicesPlaySystemSound(1104) } }
        else { DispatchQueue.main.async { UIDevice.current.playInputClick() } }
    }

    /// Next-letter odds for the invisible key targets, from the letters typed so far in this word
    func keysLetterPriors() -> [Character: Double]? {
        if let p = priorCache { return p.isEmpty ? nil : p }
        let r = computePriors()
        priorCache = r ?? [:]
        return r
    }
    /// Worked out once per keystroke, not on every touch
    private var priorCache: [Character: Double]?
    private func computePriors() -> [Character: Double]? {
        let w = entry == .none ? currentWord() : Self.trailingWord(entryText)
        return WordModel.shared.nextLetter(after: w.lowercased().replacingOccurrences(of: "’", with: "'"),
                                           prev: entry == .none ? previousWord() : nil)
    }

    override func viewWillDisappear(_ animated: Bool) {
        saveOffsets()
        super.viewWillDisappear(animated)
    }

    func keysGlobe() { advanceToNextInputMode() }

    func keysHand(_ h: String) {
        prefs.theme.hand = h
        prefs.save()
        settingsPanel.prefs = prefs
        refreshAll()
    }

    /// After slide to type, the space goes in only when another word follows (so punctuation sits right after the word)
    private struct Swiped { var word: String; var leadingSpace: Bool; var others: [String] }
    private var lastSwipe: Swiped?
    /// The space added after picking a suggestion disappears if you type punctuation next
    private var autoSpace = false

    func keysChar(_ raw: String, tap: KeyTap?) {
        if entry != .none {
            entryText += raw
            if shift == .on && !shiftHeld { shift = .off; keysView.shift = shift }
            updateEntry()
            return
        }
        var s = raw
        lastCorrection = nil
        let isWordChar = s.count == 1 && (s.first!.isLetter || s == "'")
        if lastSwipe != nil {
            if isWordChar && s != "'" { insert(" "); wordTaps = [] }
            lastSwipe = nil
        }
        if ".,!?;:)".contains(s) && s.count == 1 {
            if autoSpace && contextBefore().hasSuffix(" ") { delete(1) }
            else if s != ")" { autocorrectWord() }
        }
        autoSpace = false
        if prefs.theme.smart { s = smart(s) }
        insert(s)
        if isWordChar && raw != "'", let tap, tap.tap.typed == Character(raw.lowercased()) { wordTaps.append(tap) }
        else if raw == "'" { wordTaps.append(KeyTap(rawX: 0, rawY: 0, tap: Tap(x: 0, y: 0, typed: "'"))) }
        else { wordTaps = [] }
        if shift == .on && !shiftHeld { shift = .off }
        if kbLayer != .letters {
            typedInNumbers = true
            if raw == "'" { setLayer(.letters); return }
        }
        afterEdit()
    }

    /// Curly quotes and long dashes where the field allows them, like Smart Punctuation in iOS
    private func smart(_ s: String) -> String {
        let p = textDocumentProxy
        let last = contextBefore().last
        let opening = last == nil || last!.isWhitespace || "([{“‘—-/".contains(last!)
        switch s {
        case "\"" where (p.smartQuotesType ?? .default) != .no: return opening ? "“" : "”"
        case "'" where (p.smartQuotesType ?? .default) != .no: return opening ? "‘" : "’"
        case "-" where (p.smartDashesType ?? .default) != .no && last == "-" && !contextBefore().hasSuffix("--"):
            delete(1)
            return "—"
        default: return s
        }
    }

    func keysDelete(count: Int) {
        if entry != .none {
            if !entryText.isEmpty { entryText.removeLast() }
            updateEntry()
            return
        }
        autoSpace = false
        if count == 0 && hasSelection {
            textDocumentProxy.deleteBackward()
            resync()
            lastCorrection = nil; lastSwipe = nil
            lastOwnEdit = .distantPast
            return
        }
        let before = contextBefore()
        if count == 0, let c = lastCorrection, before.hasSuffix(c.to + c.end) {
            revertCorrection(c)
            afterEdit()
            return
        }
        lastCorrection = nil
        if count == 0, let sw = lastSwipe, before.hasSuffix(sw.word) {
            // Backspace after sliding a word takes the whole word
            delete(sw.word.count + (sw.leadingSpace ? 1 : 0))
            lastSwipe = nil
            wordTaps = []
            afterEdit()
            return
        }
        lastSwipe = nil
        if count > 20 {
            var n = 0
            var chars = Array(before)
            while let l = chars.last, l.isWhitespace { chars.removeLast(); n += 1 }
            while let l = chars.last, !l.isWhitespace { chars.removeLast(); n += 1 }
            delete(max(1, n))
            wordTaps = []
        } else {
            delete(1)
            if !wordTaps.isEmpty { wordTaps.removeLast() }
        }
        afterEdit()
    }

    private func revertCorrection(_ c: Correction) {
        delete(c.to.count + c.end.count)
        insert(c.from)
        learn(c.from)
        lastCorrection = nil
        wordTaps = []
    }

    func keysSpace() {
        if entry != .none { entryText += " "; updateEntry(); return }
        let before = contextBefore()
        let now = Date()
        let kt = textDocumentProxy.keyboardType ?? .default
        lastSwipe = nil
        autoSpace = false
        if now.timeIntervalSince(lastSpace) < 0.7, before.hasSuffix(" "), let prev = before.dropLast().last,
           prev.isLetter || prev.isNumber || "\")”’'".contains(prev), kt != .URL, kt != .emailAddress {
            delete(1)
            insert(". ")
            lastSpace = .distantPast
            lastCorrection = nil
            wordTaps = []
            afterEdit()
            return
        }
        lastSpace = now
        lastCorrection = nil
        autocorrectWord()
        lastCorrection?.end = " "
        insert(" ")
        wordTaps = []
        if kbLayer != .letters && typedInNumbers { setLayer(.letters); return }
        afterEdit()
    }

    func keysReturn() {
        switch entry {
        case .search: endEntry(); return
        case .clipTitle: titleDone(); return
        case .clipText: entryText += "\n"; updateEntry(); return
        case .none: break
        }
        lastSwipe = nil
        autoSpace = false
        lastCorrection = nil
        autocorrectWord()
        insert("\n")
        lastCorrection = nil
        wordTaps = []
        if kbLayer != .letters && typedInNumbers { setLayer(.letters); return }
        afterEdit()
    }

    func keysSwipe(_ path: [(x: Double, y: Double)]) -> Bool {
        let inEntry = entry != .none
        var before = inEntry ? entryText : contextBefore()
        var prev = Self.trailingWord(before).lowercased()
        if prev.isEmpty { prev = previousWord() ?? "" }
        let found = WordModel.shared.decodeSwipe(path, prev: prev.isEmpty ? nil : prev, limit: 5)
            .filter { !WordModel.blocked.contains($0) }
        guard !found.isEmpty else { return false }
        // Sliding after tapping a word finishes that word, like space does
        if !inEntry && lastSwipe == nil && !currentWord().isEmpty { autocorrectWord(); before = contextBefore() }
        let needsSpace = before.last.map { !$0.isWhitespace && !"([{“‘\"'—-/@#".contains($0) } ?? false
        let cased = found.map { w -> String in
            var c = w == "i" ? "I" : w.hasPrefix("i'") ? "I" + w.dropFirst() : (WordModel.shared.properCase[w] ?? w)
            if shift == .locked { c = c.uppercased() } else if shift == .on { c = c.prefix(1).uppercased() + c.dropFirst() }
            return c
        }
        if shift == .on && !shiftHeld { shift = .off }
        if inEntry {
            entryText += (needsSpace ? " " : "") + cased[0]
            updateEntry()
            return true
        }
        lastCorrection = nil
        autoSpace = false
        insert((needsSpace ? " " : "") + cased[0])
        lastSwipe = Swiped(word: cased[0], leadingSpace: needsSpace, others: Array(cased.dropFirst()))
        wordTaps = []
        afterEdit()
        return true
    }

    private var shiftHeld = false
    func keysShiftDown() {
        let now = Date()
        if shift == .locked { shift = .off }
        else if now.timeIntervalSince(lastShiftTap) < 0.32 { shift = .locked }      // double-tap, whichever way it started
        else { shift = shift == .off ? .on : .off }
        lastShiftTap = now
        shiftHeld = true
        keysView.shift = shift
        keysView.repaint()
    }

    func keysShiftOn() {
        shift = .on
        keysView.shift = shift
        keysView.repaint()
    }

    func keysSpaceChance() -> Double {
        let t = entry == .none ? contextBefore() : entryText
        let w = Self.trailingWord(t)
        if w.isEmpty {
            if t.last == " " { return -1 }
            return t.isEmpty || t.last == "\n" ? 0.02 : 0.8        // after a comma, a number...
        }
        return WordModel.shared.endChance(w.lowercased().replacingOccurrences(of: "’", with: "'"))
    }

    func keysShiftUp(chorded: Bool) {
        shiftHeld = false
        guard chorded, shift == .on else { return }
        shift = .off
        autoCap()
        keysView.shift = shift
        keysView.repaint()
    }

    func keysLayer(_ l: Layer) { setLayer(l) }

    private func setLayer(_ l: Layer) {
        kbLayer = l
        typedInNumbers = false
        if l == .letters && !shiftHeld { autoCap() }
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
        loadClips()
        mode = .clips
        refreshAll()
    }

    func keysTrackpad(_ steps: Int) {
        lastCorrection = nil; lastSwipe = nil; autoSpace = false
        textDocumentProxy.adjustTextPosition(byCharacterOffset: steps)
    }

    /// Up or down a line, keeping roughly the same column
    func keysTrackpadLine(_ dir: Int) {
        let p = textDocumentProxy
        let before = p.documentContextBeforeInput ?? ""
        let lines = before.components(separatedBy: "\n")
        let col = lines.last?.count ?? 0
        if dir < 0 {
            guard lines.count >= 2 else { p.adjustTextPosition(byCharacterOffset: -col); return }
            let prevLen = lines[lines.count - 2].count
            p.adjustTextPosition(byCharacterOffset: -(col + 1 + max(0, prevLen - min(col, prevLen))))
        } else {
            let after = p.documentContextAfterInput ?? ""
            let parts = after.components(separatedBy: "\n")
            guard parts.count >= 2 else { p.adjustTextPosition(byCharacterOffset: parts.first?.count ?? 0); return }
            p.adjustTextPosition(byCharacterOffset: parts[0].count + 1 + min(col, parts[1].count))
        }
    }

    func keysTrackpadActive(_ on: Bool) {
        UIView.animate(withDuration: 0.15) { self.bar.alpha = on ? 0 : 1 }
        // The cursor has moved: forget what we knew and read the text again
        if !on { resync(); autoCap(); updateSuggestions(); keysView.shift = shift; keysView.repaint() }
    }

    private func afterEdit() {
        priorCache = nil
        if !shiftHeld { autoCap() }
        let empty = contextBefore().isEmpty
        if empty || wasEmpty { updateReturn() }
        wasEmpty = empty
        updateSuggestions()
        // Redrawing the keys is the slowest part of a key press, and it's only needed when they look different
        let look = "\(shift)|\(keysView.returnDimmed)|\(keysView.returnTitle ?? "")|\(kbLayer)"
        if look != keyLook || keysView.shift != shift { keyLook = look; keysView.shift = shift; keysView.repaint() }
    }
    private var wasEmpty = true
    private var keyLook = ""

    // MARK: Capitals and return key

    private func autoCap() {
        if entry == .clipTitle { if entryText.isEmpty && shift != .locked { shift = .on }; return }
        if entry == .clipText {
            if shift != .locked { shift = (entryText.isEmpty || entryText.hasSuffix("\n") || entryText.hasSuffix(". ")) ? .on : .off }
            return
        }
        guard entry == .none, shift != .locked else { return }
        let proxy = textDocumentProxy
        let before = contextBefore()
        var on = false
        switch proxy.autocapitalizationType ?? .sentences {
        case .none: on = false
        case .allCharacters: on = true
        case .words: on = before.isEmpty || (before.last?.isWhitespace ?? true)
        default:
            let trimmed = before.trimmingCharacters(in: .whitespaces)
            if before.isEmpty || before.hasSuffix("\n") || trimmed.isEmpty { on = true }
            else if before.last?.isWhitespace == true {
                // Look past closing quotes and brackets: he said "no." Then
                let end = trimmed.reversed().drop { "\"”’')]".contains($0) }.first
                if let end, ".!?".contains(end) { on = true }
            }
        }
        shift = on ? .on : .off
    }

    private func updateReturn() {
        switch entry {
        case .search:
            keysView.returnTitle = "done"; keysView.returnBlue = false; keysView.returnDimmed = false
        case .clipTitle:
            keysView.returnTitle = clipFlow == .typed ? "next" : "save"; keysView.returnBlue = true; keysView.returnDimmed = false
        case .clipText:
            keysView.returnTitle = nil; keysView.returnBlue = false; keysView.returnDimmed = false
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
            keysView.returnDimmed = (proxy.enablesReturnKeyAutomatically ?? false) && !proxy.hasText && contextBefore().isEmpty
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

    private static func trailingWord(_ t: String) -> String {
        var w: [Character] = []
        for ch in t.reversed() { if ch.isLetter || ch == "'" || ch == "’" { w.append(ch) } else { break } }
        return String(w.reversed())
    }
    private func currentWord() -> String { Self.trailingWord(contextBefore()) }

    /// The word before the current one, if it's in the same sentence
    private func previousWord() -> String? {
        let t = contextBefore()
        var rest = t.dropLast(Self.trailingWord(t).count)
        guard rest.last == " " else { return nil }
        while rest.last == " " { rest = rest.dropLast() }
        let w = Self.trailingWord(String(rest.suffix(40))).lowercased().replacingOccurrences(of: "’", with: "'")
        return w.isEmpty ? nil : w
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
        return prefs.theme.autocorrect && (p.autocorrectionType ?? .default) != .no
            && kt != .URL && kt != .emailAddress && kt != .webSearch && kt != .twitter && kbLayer == .letters
    }

    // MARK: When to leave a word alone (modelled on how iOS decides)
    // - real words, even rare ones Apple's spell checker knows, are never changed
    // - brands, products, names and slang in protected.txt are never changed (iphone only gets its capitals: iPhone)
    // - your Contacts names and Text Replacements (Settings › General › Keyboard) count as words
    // - backspace right after a correction undoes it, and that word is left alone from then on
    // - a word you type and keep twice is learned
    // - capitalised words mid-sentence (names), words with numbers or inner capitals are left alone

    private var learned: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "learnedWords") ?? [])
    private func learn(_ w: String) {
        let lw = w.lowercased()
        guard !lw.isEmpty, !learned.contains(lw) else { return }
        learned.insert(lw)
        UserDefaults.standard.set(Array(learned.suffix(3000)), forKey: "learnedWords")
    }

    private var seenUnknown: [String: Int] = (UserDefaults.standard.dictionary(forKey: "seenUnknown") as? [String: Int]) ?? [:]
    private func noteKept(_ w: String) {
        let lw = w.lowercased()
        let n = (seenUnknown[lw] ?? 0) + 1
        if n >= 2 { learn(lw); seenUnknown[lw] = nil } else { seenUnknown[lw] = n }
        if seenUnknown.count > 500 { seenUnknown = [:] }
        UserDefaults.standard.set(seenUnknown, forKey: "seenUnknown")
    }

    /// Contacts names and Text Replacements from iOS
    private var lexiconWords: Set<String> = []
    private var replacements: [String: String] = [:]
    private func loadLexicon() {
        requestSupplementaryLexicon { [weak self] lex in
            var words = Set<String>(), rep = [String: String]()
            for e in lex.entries {
                let input = e.userInput.lowercased(), text = e.documentText
                if input != text.lowercased() && !input.contains(" ") { rep[input] = text }
                for part in (input + " " + text.lowercased()).split(whereSeparator: { !$0.isLetter && $0 != "'" }) { words.insert(String(part)) }
            }
            DispatchQueue.main.async { self?.lexiconWords = words; self?.replacements = rep }
        }
    }

    /// A capitalised word in the middle of a sentence is probably a name
    private func looksLikeName(_ w: String) -> Bool {
        guard let f = w.first, f.isUppercase, w.count > 1 else { return false }
        let before = contextBefore().dropLast(w.count).trimmingCharacters(in: .whitespaces)
        guard let l = before.last else { return false }
        return !".!?\n".contains(l)
    }

    /// Real words Apple's spell checker accepts that aren't in our word list (filled in the background)
    private var checkerValid: Set<String> = []
    private var guessCache: [String: [String]] = [:]

    private func isKnown(_ lw: String) -> Bool {
        WordModel.shared.contains(lw) || WordModel.shared.protectedLower.contains(lw) || learned.contains(lw)
            || lexiconWords.contains(lw) || checkerValid.contains(lw)
    }

    /// What pressing space would change the current word to, if anything
    private func correction(for w: String) -> String? {
        guard autocorrectAllowed, !w.isEmpty else { return nil }
        let lw = w.lowercased().replacingOccurrences(of: "’", with: "'")
        if let c = Self.contractions[lw] { return c.isEmpty ? nil : matchCase(c, like: w == "i" ? "I" : w) }
        if learned.contains(lw) || lexiconWords.contains(lw) { return nil }
        if let proper = WordModel.shared.properCase[lw] { return w == lw && proper != w ? proper : nil }
        if WordModel.shared.protectedLower.contains(lw) || checkerValid.contains(lw) { return nil }
        if w.contains(where: { $0.isNumber }) || w.dropFirst().contains(where: { $0.isUppercase }) || looksLikeName(w) { return nil }
        let t = taps(for: w).map(\.tap)
        // One word or several, with typos in any of them
        guard let f = WordModel.shared.fix(lw, taps: t, prev: previousWord(), isReal: { [weak self] in self?.appleKnows($0) ?? true }) else { return nil }
        guard f.contains(" ") else { return matchCase(f, like: w) }
        return matchCase(f, like: w).split(separator: " ").map { p in
            p == "i" ? "I" : p.hasPrefix("i'") ? "I" + p.dropFirst() : WordModel.shared.properCase[String(p)] ?? String(p)
        }.joined(separator: " ")
    }

    /// Apple's spell checker, asked on the spot (only for rare words, so it's seldom needed)
    private func appleKnows(_ w: String) -> Bool {
        checker.rangeOfMisspelledWord(in: w, range: NSRange(location: 0, length: (w as NSString).length), startingAt: 0,
                                      wrap: false, language: lang).location == NSNotFound
    }

    private func autocorrectWord() {
        let w = currentWord()
        guard !w.isEmpty, !hasSelection else { return }
        let mine = taps(for: w)
        let lw = w.lowercased()
        // Your Text Replacements first, exactly like the system keyboard
        if let r = replacements[lw] {
            delete(w.count)
            insert(r)
            lastCorrection = Correction(from: w, to: r)
            return
        }
        guard let f = correction(for: w), f != w else {
            if isKnown(lw) { learnTouch(mine, word: lw) }
            else if autocorrectAllowed && w.count >= 2 { noteKept(w) }
            return
        }
        delete(w.count)
        insert(f)
        lastCorrection = Correction(from: w, to: f)
        learnTouch(mine, word: f)
    }

    // MARK: Suggestions bar (predictions only appear here; nothing you type changes while you type it)

    private var barItems: [String] = []
    private var suggGen = 0
    private var suggWork: DispatchWorkItem?
    private let suggQueue = DispatchQueue(label: "notes.keyboard.suggest", qos: .utility)

    private func updateSuggestions() {
        let showBar = kb.sugg && entry == .none && mode == .keys
        let w = (entry == .none && mode == .keys) ? currentWord() : ""
        suggGen += 1
        let gen = suggGen
        suggWork?.cancel()
        if let sw = lastSwipe {
            // Other words that slide could have been
            if showBar {
                barItems = Array((sw.others + ["", "", ""]).prefix(3))
                bar.set(barItems, literal: false, highlight: nil)
            }
            return
        }
        if w.isEmpty {
            if showBar { showNextWords() }
            return
        }
        let lw = w.lowercased()
        let needCheck = !isKnown(lw) && autocorrectAllowed
        let lang = self.lang, ck = checker
        let model = WordModel.shared
        // Runs once typing pauses for a moment, never between fast keystrokes
        let work = DispatchWorkItem { [weak self] in
            let comps = showBar ? model.completions(for: lw, limit: 4) : []
            var valid = false
            var guesses: [String] = []
            if needCheck {
                let range = NSRange(location: 0, length: (w as NSString).length)
                valid = ck.rangeOfMisspelledWord(in: w, range: range, startingAt: 0, wrap: false, language: lang).location == NSNotFound
                if !valid { guesses = ck.guesses(forWordRange: range, in: w, language: lang) ?? [] }
            }
            DispatchQueue.main.async {
                guard let self, gen == self.suggGen else { return }
                if needCheck {
                    if valid { self.checkerValid.insert(lw) } else { self.guessCache[lw] = guesses }
                    if self.guessCache.count > 200 { self.guessCache = [lw: guesses] }
                }
                guard showBar else { return }
                let fix = self.correction(for: w)
                var cands: [String] = []
                if let fix { cands.append(fix) }
                cands += comps
                if fix == nil && !valid { cands += guesses.prefix(2) }
                var seen = Set<String>([lw])
                let unique = cands.map { self.matchCase($0, like: w) }.filter { seen.insert($0.lowercased()).inserted }
                self.barItems = [w] + Array(unique.prefix(2))
                while self.barItems.count < 3 { self.barItems.append("") }
                self.bar.set(self.barItems, literal: true, highlight: fix != nil && fix != w ? 1 : nil)
            }
        }
        suggWork = work
        suggQueue.asyncAfter(deadline: .now() + 0.09, execute: work)
    }

    /// Between words: what usually comes next. Right after a correction, the first slot puts back what you typed.
    private func showNextWords() {
        let up = shift != .off && kbLayer == .letters
        var next: [String] = []
        if let p = previousWord() { next = WordModel.shared.following(p, limit: 3) }
        for d in up ? ["I", "the", "I'm"] : ["the", "I", "and"] where next.count < 3 && !next.contains(d) && !(contextBefore().isEmpty && !up) { next.append(d) }
        next = next.map { $0 == "i" ? "I" : up ? $0.prefix(1).uppercased() + $0.dropFirst() : (WordModel.shared.properCase[$0] ?? $0) }
        if let c = lastCorrection, c.end == " " {
            barItems = [c.from] + Array((next + ["", ""]).prefix(2))
            bar.set(barItems, literal: true, highlight: nil)
        } else {
            barItems = Array((next + ["", "", ""]).prefix(3))
            bar.set(barItems, literal: false, highlight: nil)
        }
    }

    private func pickSuggestion(_ i: Int) {
        guard i < barItems.count, !barItems[i].isEmpty else { return }
        keysFeedback()
        let w = currentWord()
        if let sw = lastSwipe {
            delete(sw.word.count)
            insert(barItems[i])
            lastSwipe = Swiped(word: barItems[i], leadingSpace: sw.leadingSpace, others: sw.others.map { $0 == barItems[i] ? sw.word : $0 })
            afterEdit()
            return
        }
        if let c = lastCorrection, w.isEmpty, bar.literal, i == 0 {
            revertCorrection(c)
            insert(" ")
        } else if bar.literal && i == 0 {
            if !isKnown(w.lowercased()) { learn(w) }
            insert(" ")
        } else {
            delete(w.count)
            insert(barItems[i] + " ")
        }
        if shift == .on { shift = .off }
        wordTaps = []
        lastCorrection = nil
        autoSpace = true
        lastSpace = .distantPast
        afterEdit()
    }

    // MARK: Emoji

    func emojiPicked(_ e: String) { insertEmoji(e) }

    private func insertEmoji(_ e: String) {
        insert(e)
        wordTaps = []; lastSwipe = nil; autoSpace = false; lastCorrection = nil
        EmojiMemory.use(e)
        keysFeedback()
    }

    func emojiDelete(repeating: Bool) { delete(1); wordTaps = []; lastSwipe = nil; keysFeedback() }
    func emojiABC() { mode = .keys; refreshAll() }
    func panelFeedback() { keysFeedback() }

    func emojiSearch() {
        beginEntry(.search, back: .emoji, text: "")
    }

    // MARK: Paste items

    func clipUse(_ c: SharedClip, copy: Bool) {
        if copy && hasFullAccess {
            UIPasteboard.general.string = c.text
            showToast("Copied “\(c.title)”")
        } else {
            if copy { showToast("Copying needs Allow Full Access, so it was typed") }
            // insertText keeps every line break and space exactly as saved
            insert(c.text)
            wordTaps = []; lastSwipe = nil; autoSpace = false; lastCorrection = nil
            mode = .keys
            refreshAll()
        }
    }

    func clipDelete(_ c: SharedClip) {
        clips.removeAll { $0.id == c.id }
        saveClips()
        if groupOK { SharedStore.addOp(["op": "clipDel", "id": c.id]) }
        showToast("Deleted “\(c.title)”")
    }

    func clipNewFromClipboard() {
        let s = UIPasteboard.general.string ?? ""
        guard !s.isEmpty else { showToast("Nothing copied yet. Copy some text first"); return }
        clipFlow = .fromClipboard
        clipEditing = nil
        pendingClip = s
        beginEntry(.clipTitle, back: .clips, text: "")
    }

    func clipNewTyped() {
        clipFlow = .typed
        clipEditing = nil
        pendingClip = ""
        beginEntry(.clipTitle, back: .clips, text: "")
    }

    func clipRename(_ c: SharedClip) {
        clipFlow = .rename
        clipEditing = c
        pendingClip = c.text
        beginEntry(.clipTitle, back: .clips, text: c.title)
    }

    func clipEditText(_ c: SharedClip) {
        clipFlow = .editText
        clipEditing = c
        pendingTitle = c.title
        beginEntry(.clipText, back: .clips, text: c.text)
    }

    func clipMoveTop(_ c: SharedClip) {
        guard let i = clips.firstIndex(where: { $0.id == c.id }) else { return }
        clips.insert(clips.remove(at: i), at: 0)
        saveClips()
    }

    func clipSettings() {
        settingsPanel.palette = palette
        settingsPanel.prefs = prefs
        mode = .settings
        refreshAll()
    }

    func clipABC() { mode = .keys; refreshAll() }
    func clipImport() { importPastes() }

    // MARK: Export / import paste items and settings (through the clipboard, to carry them to a new install)

    static let exportTag = "NOTES-PASTES-1:"

    /// For finding out why a letter went missing: where every touch landed and what was typed for it
    private func copyReport() {
        guard hasFullAccess else { showToast("Copying needs Allow Full Access"); return }
        let v = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let keys = keysView.keys.map { "\($0.kind)@\(Int($0.frame.midX)),\(Int($0.frame.midY))" }.joined(separator: " ")
        UIPasteboard.general.string = "NOTES KEYBOARD REPORT build \(v)\nkeys \(keys)\ntouches \(TouchLog.text())"
        showToast("Copied. Paste it in a message to Claude")
    }

    private func exportPastes() {
        guard hasFullAccess else { showToast("Exporting needs Allow Full Access"); return }
        var obj: [String: Any] = ["clips": clips.map { ["id": $0.id, "title": $0.title, "text": $0.text] }]
        if let pd = try? JSONEncoder().encode(prefs), let po = try? JSONSerialization.jsonObject(with: pd) { obj["prefs"] = po }
        guard let d = try? JSONSerialization.data(withJSONObject: obj) else { return }
        UIPasteboard.general.string = Self.exportTag + d.base64EncodedString()
        showToast("Copied \(clips.count) paste item\(clips.count == 1 ? "" : "s") and settings")
    }

    private func importPastes() {
        guard hasFullAccess else { showToast("Importing needs Allow Full Access"); return }
        guard var s = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), s.hasPrefix(Self.exportTag) else {
            showToast("Copy an export first, then tap Import"); return
        }
        s.removeFirst(Self.exportTag.count)
        guard let d = Data(base64Encoded: s), let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
            showToast("That export couldn't be read"); return
        }
        var added = 0
        for c in obj["clips"] as? [[String: Any]] ?? [] {
            guard let text = c["text"] as? String else { continue }
            let title = c["title"] as? String ?? "Paste"
            if clips.contains(where: { $0.title == title && $0.text == text }) { continue }
            clips.append(SharedClip(id: c["id"] as? String ?? "k" + UUID().uuidString.prefix(12), title: title, text: text))
            added += 1
        }
        saveClips()
        if let po = obj["prefs"], let pd = try? JSONSerialization.data(withJSONObject: po), let p = try? JSONDecoder().decode(KBPrefs.self, from: pd) {
            p.save()
            applyPrefs(p)
            settingsPanel.prefs = p
        }
        showToast(added > 0 ? "Imported \(added) paste item\(added == 1 ? "" : "s")" : "Already up to date")
    }
    func clipBackspace(repeating: Bool) { delete(1); wordTaps = []; lastSwipe = nil; keysFeedback() }

    private func titleDone() {
        if clipFlow == .typed {
            // Step two: type what it pastes (return makes a new line, Save finishes)
            pendingTitle = entryText.trimmingCharacters(in: .whitespacesAndNewlines)
            beginEntry(.clipText, back: .clips, text: "")
        } else {
            saveEntry()
        }
    }

    private func saveEntry() {
        switch (entry, clipFlow) {
        case (.clipTitle, .rename):
            guard let c = clipEditing, let i = clips.firstIndex(where: { $0.id == c.id }) else { break }
            let t = entryText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { clips[i].title = t; saveClips(); showToast("Renamed") }
        case (.clipText, .editText):
            guard let c = clipEditing, let i = clips.firstIndex(where: { $0.id == c.id }) else { break }
            if !entryText.isEmpty { clips[i].text = entryText; saveClips(); showToast("Saved “\(c.title)”") }
        case (.clipText, .typed):
            guard !entryText.isEmpty else { showToast("Type what it should paste first"); return }
            addClip(title: pendingTitle, text: entryText)
        case (.clipTitle, .fromClipboard):
            addClip(title: entryText.trimmingCharacters(in: .whitespacesAndNewlines), text: pendingClip)
        default: break
        }
        endEntry()
    }

    private func addClip(title raw: String, text: String) {
        var title = raw
        if title.isEmpty {
            title = text.split(whereSeparator: { $0.isWhitespace }).prefix(3).joined(separator: " ")
            if title.count > 24 { title = String(title.prefix(24)) + "…" }
        }
        let c = SharedClip(id: "k" + UUID().uuidString.prefix(12), title: title, text: text)
        clips.append(c)
        saveClips()
        if groupOK { SharedStore.addOp(["op": "clipAdd", "clip": ["id": c.id, "title": c.title, "text": c.text]]) }
        showToast("Saved “\(title)”")
    }

    // MARK: The keyboard's own text field

    private func beginEntry(_ e: Entry, back: Mode, text: String) {
        entry = e
        entryBack = back
        entryText = text
        kbLayer = .letters
        shift = .off
        autoCap()
        updateEntry()
        refreshAll()
    }

    private func updateEntry() {
        priorCache = nil
        switch entry {
        case .search:
            let found = EmojiData.shared.search(entryText).map { $0.skins == nil ? $0.e : EmojiMemory.skin(for: $0.e) }
            entryBar.configure(icon: "magnifyingglass", text: entryText, placeholder: "Search Emoji", note: nil,
                               results: entryText.isEmpty ? EmojiMemory.recents : found)
        case .clipTitle:
            var note: String? = nil
            if clipFlow == .fromClipboard || clipFlow == .rename {
                let first = pendingClip.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
                let lines = pendingClip.components(separatedBy: "\n").count
                note = "Pastes: " + first + (lines > 1 ? "  · \(lines) lines" : "")
            } else { note = "Step 1 of 2 · then type what it pastes" }
            entryBar.configure(icon: "tag", text: entryText, placeholder: clipFlow == .rename ? "New name" : "Name this paste", note: note, results: nil)
        case .clipText:
            entryBar.configure(icon: "text.alignleft", text: entryText, placeholder: "What it pastes",
                               note: "Return adds a new line · \(pendingTitle.isEmpty ? "untitled" : pendingTitle)",
                               results: nil, multiline: true, showSave: true)
        case .none: break
        }
        autoCap()
        updateReturn()
        keysView.shift = shift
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
        UIView.animate(withDuration: 0.25, delay: 1.6, options: []) { self.toast.alpha = 0 }
    }
}

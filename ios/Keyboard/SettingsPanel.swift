import UIKit

/// Settings that live in the keyboard itself (gear in the paste panel), so they work even when
/// the signing certificate keeps the app and keyboard from sharing data.
final class SettingsPanel: UIView {
    var onChange: ((KBPrefs) -> Void)?
    var onBack: (() -> Void)?
    var onExport: (() -> Void)?
    var onReport: (() -> Void)?
    var onImport: (() -> Void)?
    var palette = KBPalette.dark { didSet { if !applying { rebuild() } } }
    var prefs = KBPrefs() { didSet { if !applying { rebuild() } } }

    private let back = UIButton(type: .system)
    private let title = UILabel()
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private var applying = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        var cfg = UIButton.Configuration.plain()
        cfg.image = UIImage(systemName: "chevron.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        cfg.title = "Paste"
        cfg.imagePadding = 4
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 6)
        back.configuration = cfg
        back.addTarget(self, action: #selector(tapBack), for: .touchUpInside)
        addSubview(back)
        title.text = "Keyboard Settings"
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        title.textAlignment = .center
        addSubview(title)
        scroll.alwaysBounceVertical = true
        scroll.showsVerticalScrollIndicator = true
        scroll.delaysContentTouches = false
        addSubview(scroll)
        stack.axis = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -12),
        ])
        rebuild()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        back.frame = CGRect(x: 4, y: 6, width: 90, height: 34)
        title.frame = CGRect(x: 90, y: 6, width: w - 180, height: 34)
        scroll.frame = CGRect(x: 0, y: 44, width: w, height: bounds.height - 44)
    }

    @objc private func tapBack() { onBack?() }

    private func changed(_ f: (inout KBPrefs) -> Void) {
        applying = true
        f(&prefs)
        prefs.save()
        onChange?(prefs)
        applying = false
        // Rebuild after the tapped control finishes handling its event
        DispatchQueue.main.async { self.rebuild() }
    }

    // MARK: Build

    private func rebuild() {
        let p = palette
        back.tintColor = p.blue
        title.textColor = p.text
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let kb = prefs.kb, t = prefs.theme

        section("Paste grid")
        group([
            segRow("Bubble style", ["Pill", "Card", "Outline", "Accent"], ["pill", "card", "outline", "accent"].firstIndex(of: kb.style) ?? 1) { i in
                self.changed { $0.kb.style = ["pill", "card", "outline", "accent"][i] } },
            segRow("Bubbles per row", ["1", "2", "3", "4"], max(0, min(3, kb.cols - 1))) { i in self.changed { $0.kb.cols = i + 1 } },
            segRow("Bubble size", ["S", "M", "L"], ["s", "m", "l"].firstIndex(of: kb.size) ?? 1) { i in
                self.changed { $0.kb.size = ["s", "m", "l"][i] } },
            switchRow("Show text preview", kb.preview) { v in self.changed { $0.kb.preview = v } },
            segRow("Tapping a bubble", ["Types it", "Copies it"], kb.tap == "copy" ? 1 : 0) { i in
                self.changed { $0.kb.tap = i == 1 ? "copy" : "type" } },
        ])

        section("Move to a new install")
        group([
            buttonRow("Export paste items", "square.and.arrow.up", "Copies them, with these settings, to the clipboard") { self.onExport?() },
            buttonRow("Import paste items", "square.and.arrow.down", "Paste an export back in from the clipboard") { self.onImport?() },
        ])

        section("Keyboard")
        group([
            switchRow("Autocorrect", t.autocorrect) { v in self.changed { $0.theme.autocorrect = v } },
            switchRow("Slide to type", t.swipe) { v in self.changed { $0.theme.swipe = v } },
            switchRow("Smart punctuation", t.smart) { v in self.changed { $0.theme.smart = v } },
            switchRow("Learn where my thumbs land", t.learnTouch) { v in self.changed { $0.theme.learnTouch = v } },
            segRow("One-handed", ["Left", "Off", "Right"], t.hand == "left" ? 0 : t.hand == "right" ? 2 : 1) { i in
                self.changed { $0.theme.hand = ["left", "off", "right"][i] } },
            switchRow("Suggestions bar", kb.sugg) { v in self.changed { $0.kb.sugg = v } },
            switchRow("Key popups", t.popups) { v in self.changed { $0.theme.popups = v } },
            switchRow("Key sounds", t.sound) { v in self.changed { $0.theme.sound = v } },
            switchRow("Lowercase keys", t.lowercase) { v in self.changed { $0.theme.lowercase = v } },
        ])

        section("Theme")
        stack.addArrangedSubview(presetStrip(t.preset))
        group([
            segRow("Keys", ["Solid", "Glass", "Outline", "Flat"], ["solid", "glass", "outline", "flat"].firstIndex(of: t.keyStyle) ?? 0) { i in
                self.changed { $0.theme.keyStyle = ["solid", "glass", "outline", "flat"][i] } },
            segRow("Shape", ["Apple", "Round", "Square", "Pill"], ["apple", "round", "square", "pill"].firstIndex(of: t.shape) ?? 0) { i in
                self.changed { $0.theme.shape = ["apple", "round", "square", "pill"][i] } },
            segRow("Letters", ["Regular", "Medium", "Bold"], ["regular", "medium", "semibold"].firstIndex(of: t.weight) ?? 0) { i in
                self.changed { $0.theme.weight = ["regular", "medium", "semibold"][i] } },
            segRow("Letter size", ["S", "M", "L"], ["s", "m", "l"].firstIndex(of: t.textSize) ?? 1) { i in
                self.changed { $0.theme.textSize = ["s", "m", "l"][i] } },
            accentRow(t.accent),
        ])
        section("If a letter goes missing")
        group([ buttonRow("Copy typing report", "ant", "Your last few minutes of key presses, to send for a fix. It includes what you typed.") { self.onReport?() } ])
        let stats = UILabel()
        stats.text = "This session: \(KeysView.pressed) key presses · \(KeysView.recovered) cancelled by iOS and typed anyway"
        stats.font = .systemFont(ofSize: 12)
        stats.textColor = palette.sub
        stats.numberOfLines = 0
        stats.textAlignment = .center
        let reset = UIButton(type: .system)
        reset.setTitle("Reset to the Apple look", for: .normal)
        reset.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
        reset.tintColor = p.blue
        reset.heightAnchor.constraint(equalToConstant: 44).isActive = true
        reset.addAction(UIAction { _ in self.changed { $0.theme = KBTheme() } }, for: .touchUpInside)
        stack.addArrangedSubview(reset)
        stack.addArrangedSubview(stats)
    }

    private func section(_ s: String) {
        let l = UILabel()
        l.text = s.uppercased()
        l.font = .systemFont(ofSize: 12, weight: .semibold)
        l.textColor = palette.sub
        let wrap = UIView()
        l.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(l)
        NSLayoutConstraint.activate([
            l.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 6),
            l.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -2),
            wrap.heightAnchor.constraint(equalToConstant: 26),
        ])
        stack.addArrangedSubview(wrap)
    }

    private func group(_ rows: [UIView]) {
        let g = UIStackView(arrangedSubviews: [])
        g.axis = .vertical
        g.backgroundColor = palette.panelChip
        g.layer.cornerRadius = 12
        g.layer.cornerCurve = .continuous
        g.clipsToBounds = true
        for (i, r) in rows.enumerated() {
            if i > 0 {
                let line = UIView(); line.backgroundColor = palette.divider
                line.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
                g.addArrangedSubview(line)
            }
            g.addArrangedSubview(r)
        }
        stack.addArrangedSubview(g)
    }

    private func label(_ s: String) -> UILabel {
        let l = UILabel()
        l.text = s
        l.font = .systemFont(ofSize: 15)
        l.textColor = palette.text
        l.setContentHuggingPriority(.defaultLow, for: .horizontal)
        l.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        l.adjustsFontSizeToFitWidth = true
        l.minimumScaleFactor = 0.75
        return l
    }

    private func row(_ views: [UIView]) -> UIView {
        let r = UIStackView(arrangedSubviews: views)
        r.axis = .horizontal
        r.alignment = .center
        r.spacing = 10
        r.isLayoutMarginsRelativeArrangement = true
        r.layoutMargins = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 10)
        r.heightAnchor.constraint(greaterThanOrEqualToConstant: 46).isActive = true
        return r
    }

    private func segRow(_ name: String, _ items: [String], _ sel: Int, _ act: @escaping (Int) -> Void) -> UIView {
        let s = UISegmentedControl(items: items)
        s.selectedSegmentIndex = sel
        s.selectedSegmentTintColor = palette.key.withAlphaComponent(1).mixed(with: palette.text, 0.15)
        s.backgroundColor = palette.panelChip
        s.setTitleTextAttributes([.foregroundColor: palette.sub, .font: UIFont.systemFont(ofSize: 13)], for: .normal)
        s.setTitleTextAttributes([.foregroundColor: palette.text, .font: UIFont.systemFont(ofSize: 13, weight: .semibold)], for: .selected)
        s.setContentHuggingPriority(.required, for: .horizontal)
        s.setContentCompressionResistancePriority(.required, for: .horizontal)
        s.addAction(UIAction { [weak s] _ in if let s { act(s.selectedSegmentIndex) } }, for: .valueChanged)
        return row([label(name), s])
    }

    private func switchRow(_ name: String, _ on: Bool, _ act: @escaping (Bool) -> Void) -> UIView {
        let sw = UISwitch()
        sw.isOn = on
        sw.onTintColor = palette.blue
        sw.setContentHuggingPriority(.required, for: .horizontal)
        sw.addAction(UIAction { [weak sw] _ in if let sw { act(sw.isOn) } }, for: .valueChanged)
        return row([label(name), sw])
    }

    private func buttonRow(_ name: String, _ icon: String, _ note: String, _ act: @escaping () -> Void) -> UIView {
        let b = UIButton(type: .system)
        var cfg = UIButton.Configuration.plain()
        cfg.title = name
        cfg.subtitle = note
        cfg.image = UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium))
        cfg.imagePadding = 10
        cfg.baseForegroundColor = palette.blue
        cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { a in
            var a = a; a.font = UIFont.systemFont(ofSize: 15, weight: .medium); return a
        }
        let sub = palette.sub
        cfg.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { a in
            var a = a; a.font = UIFont.systemFont(ofSize: 12); a.foregroundColor = sub; return a
        }
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12)
        b.configuration = cfg
        b.contentHorizontalAlignment = .leading
        b.addAction(UIAction { _ in act() }, for: .touchUpInside)
        b.heightAnchor.constraint(greaterThanOrEqualToConstant: 50).isActive = true
        return b
    }

    private func accentRow(_ cur: String) -> UIView {
        let swatches = UIStackView()
        swatches.axis = .horizontal
        swatches.spacing = 8
        for hex in KBTheme.accents {
            let b = UIButton(type: .custom)
            b.backgroundColor = UIColor(hex: hex)
            b.layer.cornerRadius = 13
            b.layer.borderWidth = hex.lowercased() == cur.lowercased() ? 2.5 : 0
            b.layer.borderColor = palette.text.cgColor
            b.widthAnchor.constraint(equalToConstant: 26).isActive = true
            b.heightAnchor.constraint(equalToConstant: 26).isActive = true
            b.addAction(UIAction { _ in self.changed { $0.theme.accent = hex } }, for: .touchUpInside)
            swatches.addArrangedSubview(b)
        }
        let sc = UIScrollView()
        sc.showsHorizontalScrollIndicator = false
        swatches.translatesAutoresizingMaskIntoConstraints = false
        sc.addSubview(swatches)
        NSLayoutConstraint.activate([
            swatches.leadingAnchor.constraint(equalTo: sc.contentLayoutGuide.leadingAnchor),
            swatches.trailingAnchor.constraint(equalTo: sc.contentLayoutGuide.trailingAnchor),
            swatches.topAnchor.constraint(equalTo: sc.contentLayoutGuide.topAnchor, constant: 2),
            swatches.bottomAnchor.constraint(equalTo: sc.contentLayoutGuide.bottomAnchor, constant: -2),
            sc.heightAnchor.constraint(equalToConstant: 30),
        ])
        let l = label("Accent")
        l.setContentHuggingPriority(.required, for: .horizontal)
        return row([l, sc])
    }

    /// Theme presets as little keyboard swatches
    private func presetStrip(_ cur: String) -> UIView {
        let sc = UIScrollView()
        sc.showsHorizontalScrollIndicator = false
        let h = UIStackView()
        h.axis = .horizontal
        h.spacing = 10
        h.translatesAutoresizingMaskIntoConstraints = false
        sc.addSubview(h)
        for pr in KBTheme.presets {
            let bg = pr.bg.map { UIColor(hex: $0) } ?? UIColor(white: 33 / 255, alpha: 1)
            let key = pr.key.map { UIColor(hex: $0) } ?? UIColor(white: 69 / 255, alpha: 1)
            let tx = pr.text.map { UIColor(hex: $0) } ?? .white
            let card = UIButton(type: .custom)
            card.backgroundColor = bg
            card.layer.cornerRadius = 12
            card.layer.cornerCurve = .continuous
            card.layer.borderWidth = pr.id == cur ? 2.5 : 0.5
            card.layer.borderColor = (pr.id == cur ? palette.blue : palette.divider).cgColor
            card.widthAnchor.constraint(equalToConstant: 74).isActive = true
            card.heightAnchor.constraint(equalToConstant: 62).isActive = true
            for i in 0..<3 {
                let k = UIView(frame: CGRect(x: 9 + CGFloat(i) * 20, y: 9, width: 16, height: 18))
                k.backgroundColor = key
                k.layer.cornerRadius = 4
                k.isUserInteractionEnabled = false
                card.addSubview(k)
            }
            let n = UILabel(frame: CGRect(x: 4, y: 34, width: 66, height: 20))
            n.text = pr.name
            n.font = .systemFont(ofSize: 12, weight: .semibold)
            n.textColor = tx
            n.textAlignment = .center
            card.addSubview(n)
            card.addAction(UIAction { _ in self.changed { $0.theme.preset = pr.id } }, for: .touchUpInside)
            h.addArrangedSubview(card)
        }
        NSLayoutConstraint.activate([
            h.leadingAnchor.constraint(equalTo: sc.contentLayoutGuide.leadingAnchor, constant: 2),
            h.trailingAnchor.constraint(equalTo: sc.contentLayoutGuide.trailingAnchor, constant: -2),
            h.topAnchor.constraint(equalTo: sc.contentLayoutGuide.topAnchor, constant: 2),
            h.bottomAnchor.constraint(equalTo: sc.contentLayoutGuide.bottomAnchor, constant: -2),
            sc.heightAnchor.constraint(equalToConstant: 66),
        ])
        return sc
    }
}

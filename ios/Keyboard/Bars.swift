import UIKit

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

// MARK: Suggestions bar: three slots and two short dividers, placed like the system one

final class SuggestionBar: UIView {
    var onPick: ((Int) -> Void)?
    var palette = KBPalette.dark { didSet { paint() } }
    private(set) var literal = false
    private var buttons: [UIButton] = []
    private var dividers: [UIView] = []
    private let chip = UIView()
    private var hl: Int?
    /// Screen width and how far our view starts from the screen edge, so dividers sit where Apple's do
    var fullW: CGFloat = 0
    var insetX: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        chip.layer.cornerRadius = 9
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
            let shown = literal && i == 0 && !t.isEmpty ? "“\(t)”" : t
            if b.title(for: .normal) != shown { b.setTitle(shown, for: .normal) }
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
        let w = bounds.width, h = bounds.height
        // Measured: dividers at 34.1% and 65.7% of the width, 24 pt tall, centred 23 pt from the top
        let fw = fullW > w ? fullW : w
        let xs = [0, (fw * 0.3412 - insetX).rounded(), (fw * 0.6567 - insetX).rounded(), w]
        for (i, b) in buttons.enumerated() { b.frame = CGRect(x: xs[i] + 4, y: 0, width: xs[i + 1] - xs[i] - 8, height: h) }
        for (i, d) in dividers.enumerated() { d.frame = CGRect(x: xs[i + 1], y: 11, width: 1, height: 24) }
        if let hl { chip.frame = CGRect(x: xs[hl] + 6, y: 5, width: xs[hl + 1] - xs[hl] - 12, height: h - 10) }
    }

    @objc private func tap(_ b: UIButton) { onPick?(b.tag) }
}

// MARK: The keyboard's own text field: emoji search, naming a paste item, typing one in

final class EntryBar: UIView {
    static let searchHeight: CGFloat = 96
    static let titleHeight: CGFloat = 76
    static let textHeight: CGFloat = 100

    var onCancel: (() -> Void)?
    var onPick: ((String) -> Void)?
    var onSave: (() -> Void)?
    var palette = KBPalette.dark { didSet { paint() } }

    private let field = UIView()
    private let icon = UIImageView()
    private let label = UILabel()
    private let caret = UIView()
    private let cancel = UIButton(type: .system)
    private let save = UIButton(type: .system)
    private let note = UILabel()
    private let results = UIScrollView()
    private var placeholder = ""
    private var text = ""
    private var multiline = false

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
        caret.layer.add(blink, forKey: "blink")
        caret.layer.cornerRadius = 1
        cancel.setImage(UIImage(systemName: "xmark.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20)), for: .normal)
        cancel.addTarget(self, action: #selector(tapCancel), for: .touchUpInside)
        addSubview(cancel)
        save.setTitle("Save", for: .normal)
        save.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        save.addTarget(self, action: #selector(tapSave), for: .touchUpInside)
        addSubview(save)
        note.font = .systemFont(ofSize: 13)
        note.lineBreakMode = .byTruncatingTail
        addSubview(note)
        results.showsHorizontalScrollIndicator = false
        addSubview(results)
        paint()
    }
    required init?(coder: NSCoder) { fatalError() }

    func configure(icon name: String, text: String, placeholder: String, note: String?, results items: [String]?,
                   multiline: Bool = false, showSave: Bool = false) {
        icon.image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium))
        self.text = text
        self.placeholder = placeholder
        self.multiline = multiline
        self.note.text = note
        self.note.isHidden = note == nil
        save.isHidden = !showSave
        label.numberOfLines = multiline ? 2 : 1
        label.lineBreakMode = .byTruncatingHead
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
        // Line breaks show as ⏎ so you can see the paragraphs you typed
        label.text = text.isEmpty ? placeholder : text.replacingOccurrences(of: "\n", with: " ⏎ ")
        label.textColor = text.isEmpty ? palette.sub : palette.text
        caret.backgroundColor = palette.blue
        cancel.tintColor = palette.sub
        save.tintColor = palette.blue
        note.textColor = palette.sub
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, side: CGFloat = w >= 700 ? 16 : 8
        var right = w - side
        if !save.isHidden { save.frame = CGRect(x: right - 52, y: 6, width: 52, height: 36); right -= 56 }
        cancel.frame = CGRect(x: right - 36, y: 6, width: 36, height: 36)
        let fh: CGFloat = multiline ? 56 : 36
        field.frame = CGRect(x: side, y: 6, width: cancel.frame.minX - side - 4, height: fh)
        icon.frame = CGRect(x: 6, y: 0, width: 26, height: 36)
        let maxW = field.bounds.width - 44
        label.frame = CGRect(x: 34, y: multiline ? 4 : 0, width: maxW, height: multiline ? 48 : 36)
        let shown = text.isEmpty ? "" : (text.replacingOccurrences(of: "\n", with: " ⏎ "))
        let tw = min(maxW, ceil((shown as NSString).size(withAttributes: [.font: label.font!]).width))
        caret.frame = multiline
            ? CGRect(x: 34 + min(maxW, tw.truncatingRemainder(dividingBy: max(1, maxW))) + 1, y: text.isEmpty ? 10 : 30, width: 2, height: 18)
            : CGRect(x: 34 + tw + 1, y: 8, width: 2, height: 20)
        note.frame = CGRect(x: side + 6, y: field.frame.maxY + 4, width: w - 2 * side - 12, height: 22)
        results.frame = CGRect(x: 0, y: 46, width: w, height: 44)
    }

    @objc private func tapCancel() { onCancel?() }
    @objc private func tapSave() { onSave?() }
}

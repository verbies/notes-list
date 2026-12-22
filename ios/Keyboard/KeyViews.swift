import UIKit

/// One key cap: rounded, flat gray in dark mode, white with a hairline shadow in light mode.
final class KeyCapView: UIView {
    let label = UILabel()
    let icon = UIImageView()
    private(set) var kind: KeyKind = .space
    var labelOffsetY: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.cornerRadius = 9
        layer.cornerCurve = .circular
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        icon.contentMode = .center
        addSubview(label)
        addSubview(icon)
    }
    required init?(coder: NSCoder) { fatalError() }

    private var signature = ""
    private static var images: [String: UIImage] = [:]

    func configure(kind: KeyKind, title: String?, symbol: String?, symbolPoint: CGFloat = 20, symbolWeight: UIImage.SymbolWeight = .regular,
                   font: UIFont, palette p: KBPalette, pressed: Bool, blue: Bool = false, dimmed: Bool = false) {
        // Skip all work when nothing about this key changed (most keys, most keystrokes)
        let sig = "\(title ?? "")|\(symbol ?? "")|\(symbolPoint)|\(font.pointSize)|\(pressed)|\(blue)|\(dimmed)|\(p.gen)|\(p.dark)|\(labelOffsetY)"
        if sig == signature { return }
        signature = sig
        self.kind = kind
        label.text = title
        label.font = font
        label.isHidden = title == nil
        if let symbol {
            let key = "\(symbol)|\(symbolPoint)|\(symbolWeight.rawValue)"
            if Self.images[key] == nil {
                Self.images[key] = symbol == "custom.smiley" ? Self.smiley(symbolPoint)
                    : UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: symbolPoint, weight: symbolWeight))
            }
            icon.image = Self.images[key]
            icon.isHidden = false
        } else { icon.isHidden = true }
        let fg = blue ? UIColor.white : p.text
        label.textColor = dimmed ? fg.withAlphaComponent(0.35) : fg
        icon.tintColor = dimmed ? fg.withAlphaComponent(0.35) : fg
        backgroundColor = blue ? (pressed ? p.blue.withAlphaComponent(0.75) : p.blue) : (pressed ? p.keyPressed : p.key)
        radius = p.radius
        pill = p.pill
        layer.borderWidth = blue ? 0 : p.borderWidth
        layer.borderColor = p.border?.cgColor
        if p.dark || p.borderWidth > 0 {
            layer.shadowOpacity = 0
        } else {
            layer.shadowColor = p.shadow.cgColor
            layer.shadowOffset = CGSize(width: 0, height: 1)
            layer.shadowRadius = 0
            layer.shadowOpacity = 1
        }
        setNeedsLayout()
    }

    private var radius: CGFloat = 9
    private var pill = false

    /// Apple's emoji key: a solid white face with the eyes and smile cut out (drawn here so it's always filled)
    static func smiley(_ size: CGFloat) -> UIImage {
        let d = size * 1.05
        let img = UIGraphicsImageRenderer(size: CGSize(width: d, height: d)).image { ctx in
            let c = ctx.cgContext
            c.setFillColor(UIColor.black.cgColor)
            c.fillEllipse(in: CGRect(x: 0, y: 0, width: d, height: d))
            c.setBlendMode(.clear)
            let ew = d * 0.12, eh = d * 0.2
            c.fillEllipse(in: CGRect(x: d * 0.3 - ew / 2, y: d * 0.27, width: ew, height: eh))
            c.fillEllipse(in: CGRect(x: d * 0.7 - ew / 2, y: d * 0.27, width: ew, height: eh))
            let mouth = UIBezierPath()
            mouth.move(to: CGPoint(x: d * 0.22, y: d * 0.55))
            mouth.addCurve(to: CGPoint(x: d * 0.78, y: d * 0.55), controlPoint1: CGPoint(x: d * 0.3, y: d * 0.86), controlPoint2: CGPoint(x: d * 0.7, y: d * 0.86))
            mouth.addCurve(to: CGPoint(x: d * 0.22, y: d * 0.55), controlPoint1: CGPoint(x: d * 0.62, y: d * 0.6), controlPoint2: CGPoint(x: d * 0.38, y: d * 0.6))
            mouth.close()
            c.addPath(mouth.cgPath)
            c.fillPath()
        }
        return img.withRenderingMode(.alwaysTemplate)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = pill ? min(bounds.height, bounds.width) / 2 : radius
        label.frame = bounds.insetBy(dx: 2, dy: 0).offsetBy(dx: 0, dy: labelOffsetY)
        icon.frame = bounds
        if layer.shadowOpacity > 0 {
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath
        }
    }
}

/// The balloon that pops up above a letter while your finger is on it.
final class KeyPopupView: UIView {
    private let shape = CAShapeLayer()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.addSublayer(shape)
        label.textAlignment = .center
        addSubview(label)
        shape.shadowColor = UIColor.black.cgColor
        shape.shadowOpacity = 0.28
        shape.shadowRadius = 4
        shape.shadowOffset = CGSize(width: 0, height: 1)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// `key` is in this view's superview's coordinates; the popup fills that superview.
    func show(text: String, key k: CGRect, in bounds: CGRect, palette p: KBPalette) {
        frame = bounds
        let ext: CGFloat = k.width < 44 ? 11 : 8
        let pw = k.width + 2 * ext
        let th = max(34, min(k.height * 1.08, k.minY - 2))
        var tx = k.midX - pw / 2
        tx = max(2, min(bounds.width - 2 - pw, tx))
        let top = CGRect(x: tx, y: max(0, k.minY - th - 4), width: pw, height: th)
        let neckBottom = k.minY + min(12, k.height * 0.28)
        let r: CGFloat = 10, r2: CGFloat = p.pill ? min(12, k.width / 2) : p.radius

        let path = UIBezierPath()
        path.move(to: CGPoint(x: top.minX, y: top.minY + r))
        path.addArc(withCenter: CGPoint(x: top.minX + r, y: top.minY + r), radius: r, startAngle: .pi, endAngle: 1.5 * .pi, clockwise: true)
        path.addLine(to: CGPoint(x: top.maxX - r, y: top.minY))
        path.addArc(withCenter: CGPoint(x: top.maxX - r, y: top.minY + r), radius: r, startAngle: 1.5 * .pi, endAngle: 0, clockwise: true)
        path.addLine(to: CGPoint(x: top.maxX, y: top.maxY - 2))
        path.addCurve(to: CGPoint(x: k.maxX, y: neckBottom),
                      controlPoint1: CGPoint(x: top.maxX, y: top.maxY + (neckBottom - top.maxY) * 0.45),
                      controlPoint2: CGPoint(x: k.maxX, y: top.maxY + (neckBottom - top.maxY) * 0.4))
        path.addLine(to: CGPoint(x: k.maxX, y: k.maxY - r2))
        path.addArc(withCenter: CGPoint(x: k.maxX - r2, y: k.maxY - r2), radius: r2, startAngle: 0, endAngle: 0.5 * .pi, clockwise: true)
        path.addLine(to: CGPoint(x: k.minX + r2, y: k.maxY))
        path.addArc(withCenter: CGPoint(x: k.minX + r2, y: k.maxY - r2), radius: r2, startAngle: 0.5 * .pi, endAngle: .pi, clockwise: true)
        path.addLine(to: CGPoint(x: k.minX, y: neckBottom))
        path.addCurve(to: CGPoint(x: top.minX, y: top.maxY - 2),
                      controlPoint1: CGPoint(x: k.minX, y: top.maxY + (neckBottom - top.maxY) * 0.4),
                      controlPoint2: CGPoint(x: top.minX, y: top.maxY + (neckBottom - top.maxY) * 0.45))
        path.close()

        // No implicit animation: the popup must jump straight to the new key, not glide there
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.path = path.cgPath
        shape.shadowPath = path.cgPath          // without this, every popup is rendered offscreen
        shape.fillColor = p.popup.cgColor
        shape.shadowOpacity = p.dark ? 0.35 : 0.22
        CATransaction.commit()
        label.text = text
        label.textColor = p.text
        label.font = .systemFont(ofSize: (text.count > 1 ? 26 : 33) + p.textDelta, weight: p.weight)
        label.frame = top.offsetBy(dx: 0, dy: -2)
        isHidden = false
    }
}

/// Long-press on e, a, n… shows the accented versions; slide to pick.
final class AccentPickerView: UIView {
    private var cells: [UILabel] = []
    private let highlight = UIView()
    private(set) var selected = 0
    private(set) var options: [String] = []
    private let cellW: CGFloat

    init(options: [String], key k: CGRect, in bounds: CGRect, cellWidth: CGFloat, palette p: KBPalette, fontSize: CGFloat = 26, start first: Int? = nil) {
        self.options = options
        self.cellW = cellWidth
        let w = CGFloat(options.count) * cellWidth + 12
        let h = k.height + 8
        var x = k.minX - 6
        if x + w > bounds.width - 2 { x = k.maxX + 6 - w }
        x = max(2, x)
        super.init(frame: CGRect(x: x, y: max(0, k.minY - h - 6), width: w, height: h))
        isUserInteractionEnabled = false
        backgroundColor = p.popup
        layer.cornerRadius = 10
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = p.dark ? 0.35 : 0.22
        layer.shadowRadius = 5
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowPath = UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: w, height: h), cornerRadius: 10).cgPath
        highlight.backgroundColor = p.blue
        highlight.layer.cornerRadius = 7
        highlight.layer.cornerCurve = .continuous
        addSubview(highlight)
        for (i, o) in options.enumerated() {
            let l = UILabel(frame: CGRect(x: 6 + CGFloat(i) * cellWidth, y: 4, width: cellWidth, height: h - 8))
            l.text = o
            l.textAlignment = .center
            l.font = .systemFont(ofSize: fontSize)
            l.textColor = p.text
            addSubview(l)
            cells.append(l)
        }
        // Start on the option nearest the key, like the system keyboard
        let start = k.midX - x - 6
        select(first ?? Int(max(0, start) / cellWidth), palette: p)
    }
    required init?(coder: NSCoder) { fatalError() }

    func select(_ i: Int, palette p: KBPalette) {
        selected = max(0, min(options.count - 1, i))
        highlight.frame = cells[selected].frame.insetBy(dx: 1, dy: 0)
        for (k, c) in cells.enumerated() { c.textColor = k == selected ? .white : p.text }
    }

    func select(atX x: CGFloat, palette p: KBPalette) {
        select(Int((x - frame.minX - 6) / cellW), palette: p)
    }

    var choice: String { options[selected] }
}

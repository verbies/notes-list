import UIKit

protocol ClipPanelDelegate: AnyObject {
    func clipUse(_ c: SharedClip, copy: Bool)
    func clipDelete(_ c: SharedClip)
    func clipNew()
    func clipABC()
    func clipBackspace(repeating: Bool)
    func panelFeedback()
}

/// The grid of paste bubbles behind the clipboard key.
final class ClipPanel: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    weak var delegate: ClipPanelDelegate?
    var palette = KBPalette.dark { didSet { apply() } }
    var settings = SharedKB() { didSet { grid.collectionViewLayout.invalidateLayout(); grid.reloadData() } }
    var accent = UIColor.systemBlue { didSet { grid.reloadData() } }
    var clips: [SharedClip] = [] { didSet { grid.reloadData(); updateEmpty() } }
    var fullAccess = true { didSet { updateEmpty() } }
    /// false when the signing certificate removed the shared App Group: items then live in the keyboard only
    var linked = true { didSet { updateEmpty() } }
    private let banner = UILabel()

    private let header = UILabel()
    private let newBtn = UIButton(type: .system)
    private let layout = UICollectionViewFlowLayout()
    private lazy var grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private let empty = UILabel()
    private let bar = UIView()
    private let abc = UIButton(type: .custom)
    private let del = DeleteButton()
    private let menu = UIStackView()
    private var menuClip: SharedClip?
    private let menuBack = UIControl()

    override init(frame: CGRect) {
        super.init(frame: frame)
        header.text = "Paste"
        header.font = .systemFont(ofSize: 16, weight: .semibold)
        addSubview(header)
        newBtn.setTitle("＋ New", for: .normal)
        newBtn.titleLabel?.font = .systemFont(ofSize: 15, weight: .regular)
        newBtn.addTarget(self, action: #selector(tapNew), for: .touchUpInside)
        addSubview(newBtn)

        layout.minimumInteritemSpacing = 8
        layout.minimumLineSpacing = 8
        grid.backgroundColor = .clear
        grid.alwaysBounceVertical = true
        grid.dataSource = self
        grid.delegate = self
        grid.delaysContentTouches = false
        grid.register(ClipCell.self, forCellWithReuseIdentifier: "c")
        let lp = UILongPressGestureRecognizer(target: self, action: #selector(longPress(_:)))
        lp.minimumPressDuration = 0.4
        grid.addGestureRecognizer(lp)
        addSubview(grid)

        banner.font = .systemFont(ofSize: 12)
        banner.textAlignment = .center
        banner.text = "Not linked to the Notes app · items are saved in this keyboard"
        addSubview(banner)

        empty.numberOfLines = 0
        empty.textAlignment = .center
        empty.font = .systemFont(ofSize: 14)
        addSubview(empty)

        addSubview(bar)
        abc.setTitle("ABC", for: .normal)
        abc.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
        abc.addTarget(self, action: #selector(tapABC), for: .touchUpInside)
        bar.addSubview(abc)
        del.onDelete = { [weak self] rep in self?.delegate?.clipBackspace(repeating: rep) }
        bar.addSubview(del)

        menuBack.backgroundColor = UIColor(white: 0, alpha: 0.35)
        menuBack.isHidden = true
        menuBack.addTarget(self, action: #selector(closeMenu), for: .touchUpInside)
        addSubview(menuBack)
        menu.axis = .vertical
        menu.spacing = 0
        menu.layer.cornerRadius = 14
        menu.layer.cornerCurve = .continuous
        menu.clipsToBounds = true
        menu.isHidden = true
        addSubview(menu)
        apply()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        header.textColor = palette.text
        newBtn.tintColor = palette.blue
        empty.textColor = palette.sub
        banner.textColor = palette.sub
        abc.setTitleColor(palette.text, for: .normal)
        del.tintColor = palette.text
        menu.backgroundColor = palette.popup
        grid.reloadData()
    }

    private func updateEmpty() {
        if !fullAccess {
            empty.text = "Allow Full Access is off for this keyboard, so it can't see your paste items.\n\nSettings › General › Keyboard › Keyboards › Notes › Allow Full Access\n(if it's already on, turn it off and on again)"
        } else if clips.isEmpty {
            empty.text = linked
                ? "No paste items yet.\nCopy some text and tap ＋ New, or add them in the Notes app under Settings › Paste items."
                : "No paste items yet.\nCopy some text and tap ＋ New."
        } else { empty.text = nil }
        banner.isHidden = !fullAccess || linked
        setNeedsLayout()
        empty.isHidden = empty.text == nil
        newBtn.isHidden = !fullAccess
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, h = bounds.height
        let side: CGFloat = w >= 700 ? 16 : 10
        header.frame = CGRect(x: side + 2, y: 8, width: 160, height: 30)
        newBtn.sizeToFit()
        newBtn.frame = CGRect(x: w - side - newBtn.bounds.width - 2, y: 8, width: newBtn.bounds.width + 2, height: 30)
        let barH: CGFloat = 44
        bar.frame = CGRect(x: 0, y: h - barH, width: w, height: barH)
        abc.frame = CGRect(x: side, y: 4, width: 50, height: 36)
        del.frame = CGRect(x: w - side - 50, y: 4, width: 50, height: 36)
        banner.frame = CGRect(x: side, y: 38, width: w - 2 * side, height: 16)
        let gy: CGFloat = banner.isHidden ? 44 : 58
        grid.frame = CGRect(x: 0, y: gy, width: w, height: h - gy - barH)
        layout.sectionInset = UIEdgeInsets(top: 2, left: side, bottom: 8, right: side)
        empty.frame = grid.frame.insetBy(dx: 28, dy: 8)
        menuBack.frame = bounds
        layout.invalidateLayout()
    }

    // MARK: Grid

    private var cellHeight: CGFloat {
        let base: CGFloat = settings.size == "s" ? 38 : settings.size == "l" ? 66 : 50
        return base + (settings.preview && settings.size != "s" ? 14 : 0)
    }

    func collectionView(_ cv: UICollectionView, numberOfItemsInSection s: Int) -> Int { fullAccess ? clips.count : 0 }

    func collectionView(_ cv: UICollectionView, layout l: UICollectionViewLayout, sizeForItemAt ip: IndexPath) -> CGSize {
        let cols = CGFloat(max(1, min(4, settings.cols)))
        let inner = cv.bounds.width - layout.sectionInset.left - layout.sectionInset.right
        return CGSize(width: floor((inner - (cols - 1) * layout.minimumInteritemSpacing) / cols), height: cellHeight)
    }

    func collectionView(_ cv: UICollectionView, cellForItemAt ip: IndexPath) -> UICollectionViewCell {
        let c = cv.dequeueReusableCell(withReuseIdentifier: "c", for: ip) as! ClipCell
        c.configure(clips[ip.item], s: settings, palette: palette, accent: accent)
        return c
    }

    func collectionView(_ cv: UICollectionView, didSelectItemAt ip: IndexPath) {
        delegate?.panelFeedback()
        delegate?.clipUse(clips[ip.item], copy: settings.tap == "copy")
    }

    @objc private func tapNew() { delegate?.clipNew() }
    @objc private func tapABC() { delegate?.clipABC() }

    // MARK: Hold a bubble: the other action, or delete

    @objc private func longPress(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began, let ip = grid.indexPathForItem(at: g.location(in: grid)) else { return }
        delegate?.panelFeedback()
        showMenu(for: clips[ip.item])
    }

    private func showMenu(for c: SharedClip) {
        menuClip = c
        menu.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let copyFirst = settings.tap != "copy"
        let items: [(String, String, UIColor, Selector)] = [
            (copyFirst ? "Copy" : "Type it", copyFirst ? "doc.on.doc" : "keyboard", palette.text, #selector(menuAlt)),
            ("Delete", "trash", .systemRed, #selector(menuDelete)),
            ("Cancel", "xmark", palette.sub, #selector(closeMenu)),
        ]
        for (i, it) in items.enumerated() {
            let b = UIButton(type: .system)
            var cfg = UIButton.Configuration.plain()
            cfg.title = it.0
            cfg.image = UIImage(systemName: it.1, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .medium))
            cfg.imagePadding = 8
            cfg.baseForegroundColor = it.2
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
            b.configuration = cfg
            b.contentHorizontalAlignment = .leading
            b.heightAnchor.constraint(equalToConstant: 44).isActive = true
            b.addTarget(self, action: it.3, for: .touchUpInside)
            menu.addArrangedSubview(b)
            if i < items.count - 1 {
                let line = UIView(); line.backgroundColor = palette.divider
                line.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
                menu.addArrangedSubview(line)
            }
        }
        let w: CGFloat = 220
        menu.frame = CGRect(x: (bounds.width - w) / 2, y: max(8, (bounds.height - 134) / 2), width: w, height: 133)
        menuBack.isHidden = false
        menu.isHidden = false
        bringSubviewToFront(menuBack); bringSubviewToFront(menu)
    }

    @objc private func closeMenu() { menu.isHidden = true; menuBack.isHidden = true; menuClip = nil }
    @objc private func menuAlt() {
        if let c = menuClip { delegate?.clipUse(c, copy: settings.tap != "copy") }
        closeMenu()
    }
    @objc private func menuDelete() {
        if let c = menuClip { delegate?.clipDelete(c) }
        closeMenu()
    }
}

final class ClipCell: UICollectionViewCell {
    private let title = UILabel()
    private let sub = UILabel()
    private var pressBg: UIColor = .clear
    private var restBg: UIColor = .clear

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.cornerCurve = .continuous
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        sub.font = .systemFont(ofSize: 12.5)
        contentView.addSubview(title)
        contentView.addSubview(sub)
    }
    required init?(coder: NSCoder) { fatalError() }

    private var centered = false

    func configure(_ c: SharedClip, s: SharedKB, palette p: KBPalette, accent: UIColor) {
        title.text = c.title.isEmpty ? "Untitled" : c.title
        let first = c.text.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        sub.text = first
        sub.isHidden = !(s.preview && s.size != "s")
        centered = s.style == "pill"
        title.textAlignment = centered ? .center : .left
        sub.textAlignment = centered ? .center : .left
        title.font = .systemFont(ofSize: s.size == "l" ? 16.5 : s.size == "s" ? 14 : 15, weight: .semibold)
        let layer = contentView.layer
        layer.borderWidth = 0
        switch s.style {
        case "outline":
            restBg = .clear
            layer.borderWidth = 1
            layer.borderColor = p.text.withAlphaComponent(0.28).cgColor
            title.textColor = p.text; sub.textColor = p.sub
        case "accent":
            restBg = accent.withAlphaComponent(0.24)
            title.textColor = accent; sub.textColor = accent.withAlphaComponent(0.75)
        default:
            restBg = p.key
            title.textColor = p.text; sub.textColor = p.sub
        }
        pressBg = s.style == "accent" ? accent.withAlphaComponent(0.4) : p.keyPressed
        contentView.backgroundColor = restBg
        if !p.dark && s.style != "outline" && s.style != "accent" {
            layer.shadowColor = p.shadow.cgColor; layer.shadowOffset = CGSize(width: 0, height: 1); layer.shadowRadius = 0; layer.shadowOpacity = 1
        } else { layer.shadowOpacity = 0 }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = contentView.bounds
        contentView.layer.cornerRadius = centered ? b.height / 2 : 12
        let pad: CGFloat = centered ? 14 : 12
        if sub.isHidden {
            title.frame = CGRect(x: pad, y: 0, width: b.width - 2 * pad, height: b.height)
        } else {
            let th: CGFloat = 19, sh: CGFloat = 16
            let y0 = (b.height - th - sh) / 2
            title.frame = CGRect(x: pad, y: y0, width: b.width - 2 * pad, height: th)
            sub.frame = CGRect(x: pad, y: y0 + th, width: b.width - 2 * pad, height: sh)
        }
    }

    override var isHighlighted: Bool { didSet { contentView.backgroundColor = isHighlighted ? pressBg : restBg } }
}

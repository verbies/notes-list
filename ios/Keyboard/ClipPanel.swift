import UIKit

protocol ClipPanelDelegate: AnyObject {
    func clipUse(_ c: SharedClip, copy: Bool)
    func clipDelete(_ c: SharedClip)
    func clipNewFromClipboard()
    func clipNewTyped()
    func clipRename(_ c: SharedClip)
    func clipEditText(_ c: SharedClip)
    func clipMoveTop(_ c: SharedClip)
    func clipSettings()
    func clipImport()
    func clipABC()
    func clipBackspace(repeating: Bool)
    func panelFeedback()
}

/// The grid of paste bubbles behind the clipboard key, with its own settings (gear).
final class ClipPanel: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    weak var delegate: ClipPanelDelegate?
    var palette = KBPalette.dark { didSet { apply() } }
    var settings = SharedKB() { didSet { grid.collectionViewLayout.invalidateLayout(); grid.reloadData() } }
    var accent = UIColor.systemBlue { didSet { grid.reloadData() } }
    var clips: [SharedClip] = [] { didSet { grid.reloadData(); updateEmpty() } }
    var fullAccess = true { didSet { updateEmpty() } }

    private let header = UILabel()
    private let gear = UIButton(type: .system)
    private let newBtn = UIButton(type: .system)
    private let layout = UICollectionViewFlowLayout()
    private lazy var grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private let empty = UILabel()
    private let bar = UIView()
    private let abc = UIButton(type: .custom)
    private let del = DeleteButton()
    private let menu = UIStackView()
    private let menuTitle = UILabel()
    private var menuClip: SharedClip?
    private let menuBack = UIControl()

    override init(frame: CGRect) {
        super.init(frame: frame)
        header.text = "Paste"
        header.font = .systemFont(ofSize: 16, weight: .semibold)
        addSubview(header)
        gear.setImage(UIImage(systemName: "gearshape", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .regular)), for: .normal)
        gear.addTarget(self, action: #selector(tapGear), for: .touchUpInside)
        addSubview(gear)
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

        menuBack.backgroundColor = UIColor(white: 0, alpha: 0.4)
        menuBack.isHidden = true
        menuBack.addTarget(self, action: #selector(closeMenu), for: .touchUpInside)
        addSubview(menuBack)
        menu.axis = .vertical
        menu.layer.cornerRadius = 14
        menu.layer.cornerCurve = .continuous
        menu.clipsToBounds = true
        menu.isHidden = true
        addSubview(menu)
        menuTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        menuTitle.textAlignment = .center
        menuTitle.heightAnchor.constraint(equalToConstant: 30).isActive = true
        apply()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        header.textColor = palette.text
        gear.tintColor = palette.text
        newBtn.tintColor = palette.blue
        empty.textColor = palette.sub
        abc.setTitleColor(palette.text, for: .normal)
        del.tintColor = palette.text
        menu.backgroundColor = palette.popup
        menuTitle.textColor = palette.sub
        grid.reloadData()
    }

    private func updateEmpty() {
        if clips.isEmpty {
            empty.text = fullAccess
                ? "No paste items yet.\nCopy some text and tap ＋ New, or type one in."
                : "No paste items yet. Tap ＋ New to type one in.\nTo save what you copy, turn on Allow Full Access:\nSettings › General › Keyboard › Keyboards › Notes"
        } else { empty.text = nil }
        empty.isHidden = empty.text == nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, h = bounds.height
        let side: CGFloat = w >= 700 ? 16 : 12
        header.frame = CGRect(x: side + 2, y: 8, width: 120, height: 30)
        newBtn.sizeToFit()
        newBtn.frame = CGRect(x: w - side - newBtn.bounds.width - 2, y: 8, width: newBtn.bounds.width + 2, height: 30)
        gear.frame = CGRect(x: newBtn.frame.minX - 44, y: 6, width: 36, height: 34)
        let barH: CGFloat = 44
        bar.frame = CGRect(x: 0, y: h - barH, width: w, height: barH)
        abc.frame = CGRect(x: side - 2, y: 4, width: 50, height: 36)
        del.frame = CGRect(x: w - side - 48, y: 4, width: 50, height: 36)
        grid.frame = CGRect(x: 0, y: 44, width: w, height: h - 44 - barH)
        layout.sectionInset = UIEdgeInsets(top: 2, left: side, bottom: 8, right: side)
        empty.frame = grid.frame.insetBy(dx: 24, dy: 8)
        menuBack.frame = bounds
        layout.invalidateLayout()
    }

    // MARK: Grid

    private var cellHeight: CGFloat {
        let base: CGFloat = settings.size == "s" ? 38 : settings.size == "l" ? 66 : 50
        return base + (settings.preview && settings.size != "s" ? 14 : 0)
    }

    func collectionView(_ cv: UICollectionView, numberOfItemsInSection s: Int) -> Int { clips.count }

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

    @objc private func tapGear() { delegate?.clipSettings() }
    @objc private func tapABC() { delegate?.clipABC() }

    @objc private func tapNew() {
        if fullAccess {
            showMenu(title: "New paste item", [
                ("From what you copied", "doc.on.clipboard", palette.text, { [weak self] in self?.delegate?.clipNewFromClipboard() }),
                ("Type it in", "keyboard", palette.text, { [weak self] in self?.delegate?.clipNewTyped() }),
                ("Import from the Notes app", "square.and.arrow.down", palette.text, { [weak self] in self?.delegate?.clipImport() }),
                ("Cancel", "xmark", palette.sub, {}),
            ])
        } else {
            delegate?.clipNewTyped()
        }
    }

    // MARK: Hold a bubble

    @objc private func longPress(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began, let ip = grid.indexPathForItem(at: g.location(in: grid)) else { return }
        delegate?.panelFeedback()
        let c = clips[ip.item]
        let copyFirst = settings.tap != "copy"
        showMenu(title: c.title, [
            (copyFirst ? "Copy" : "Type it", copyFirst ? "doc.on.doc" : "keyboard", palette.text, { [weak self] in self?.delegate?.clipUse(c, copy: copyFirst) }),
            ("Rename", "pencil", palette.text, { [weak self] in self?.delegate?.clipRename(c) }),
            ("Edit text", "text.alignleft", palette.text, { [weak self] in self?.delegate?.clipEditText(c) }),
            ("Move to top", "arrow.up.to.line", palette.text, { [weak self] in self?.delegate?.clipMoveTop(c) }),
            ("Delete", "trash", .systemRed, { [weak self] in self?.delegate?.clipDelete(c) }),
        ])
    }

    private var actions: [() -> Void] = []

    private func showMenu(title: String, _ items: [(String, String, UIColor, () -> Void)]) {
        menu.arrangedSubviews.forEach { $0.removeFromSuperview() }
        actions = items.map(\.3)
        menuTitle.text = title
        menu.addArrangedSubview(menuTitle)
        let rowH: CGFloat = min(40, max(32, (bounds.height - 30 - 16) / CGFloat(items.count)))
        for (i, it) in items.enumerated() {
            let line = UIView(); line.backgroundColor = palette.divider
            line.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
            menu.addArrangedSubview(line)
            let b = UIButton(type: .system)
            var cfg = UIButton.Configuration.plain()
            cfg.title = it.0
            cfg.image = UIImage(systemName: it.1, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .medium))
            cfg.imagePadding = 10
            cfg.baseForegroundColor = it.2
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
            b.configuration = cfg
            b.contentHorizontalAlignment = .leading
            b.heightAnchor.constraint(equalToConstant: rowH).isActive = true
            b.tag = i
            b.addTarget(self, action: #selector(menuTap(_:)), for: .touchUpInside)
            menu.addArrangedSubview(b)
        }
        let h = 30 + CGFloat(items.count) * (rowH + 0.5)
        let w = min(260, bounds.width - 32)
        menu.frame = CGRect(x: (bounds.width - w) / 2, y: max(6, (bounds.height - h) / 2), width: w, height: h)
        menuBack.isHidden = false
        menu.isHidden = false
        bringSubviewToFront(menuBack); bringSubviewToFront(menu)
    }

    @objc private func menuTap(_ b: UIButton) {
        let a = b.tag < actions.count ? actions[b.tag] : nil
        closeMenu()
        a?()
    }

    @objc private func closeMenu() { menu.isHidden = true; menuBack.isHidden = true }
}

final class ClipCell: UICollectionViewCell {
    private let title = UILabel()
    private let sub = UILabel()
    private var pressBg: UIColor = .clear
    private var restBg: UIColor = .clear
    private var centered = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.cornerCurve = .continuous
        sub.font = .systemFont(ofSize: 12.5)
        contentView.addSubview(title)
        contentView.addSubview(sub)
    }
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ c: SharedClip, s: SharedKB, palette p: KBPalette, accent: UIColor) {
        title.text = c.title.isEmpty ? "Untitled" : c.title
        sub.text = c.text.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        sub.isHidden = !(s.preview && s.size != "s")
        centered = s.style == "pill"
        title.textAlignment = centered ? .center : .left
        sub.textAlignment = centered ? .center : .left
        title.font = .systemFont(ofSize: s.size == "l" ? 16.5 : s.size == "s" ? 14 : 15, weight: .semibold)
        let l = contentView.layer
        l.borderWidth = 0
        switch s.style {
        case "outline":
            restBg = .clear
            l.borderWidth = 1
            l.borderColor = p.text.withAlphaComponent(0.28).cgColor
            title.textColor = p.text; sub.textColor = p.sub
        case "accent":
            restBg = accent.withAlphaComponent(0.24)
            title.textColor = accent; sub.textColor = accent.withAlphaComponent(0.75)
        default:
            restBg = p.key.withAlphaComponent(max(0.35, p.key.cgColor.alpha))
            title.textColor = p.text; sub.textColor = p.sub
            if p.borderWidth > 0 { l.borderWidth = p.borderWidth; l.borderColor = p.border?.cgColor }
        }
        pressBg = s.style == "accent" ? accent.withAlphaComponent(0.4) : p.keyPressed
        contentView.backgroundColor = restBg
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

import UIKit

// MARK: Data (emoji.json: Apple's categories and order, Emoji 17.0; Emoji 18.0 appears from iOS 27.4)

final class EmojiData {
    struct E { let e: String; let k: String; let skins: [String]? }
    struct Cat { let name: String; let icon: String; var items: [E] }

    static let shared = EmojiData()
    private(set) var cats: [Cat] = []
    private let icons = ["face.smiling", "dog", "carrot", "soccerball", "car", "lightbulb", "heart", "flag"]

    private init() {
        guard let url = Bundle.main.url(forResource: "emoji", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        let has18 = ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 27, minorVersion: 4, patchVersion: 0))
        for (i, c) in arr.enumerated() {
            let list = (c["e"] as? [[String: Any]] ?? []).compactMap { d -> E? in
                guard let e = d["e"] as? String else { return nil }
                if let v = d["v"] as? Int, v >= 18, !has18 { return nil }
                return E(e: e, k: d["k"] as? String ?? "", skins: d["s"] as? [String])
            }
            cats.append(Cat(name: c["n"] as? String ?? "", icon: i < icons.count ? icons[i] : "circle", items: list))
        }
    }

    private lazy var byChar: [String: E] = {
        var m: [String: E] = [:]
        for c in cats { for e in c.items { m[e.e] = e; e.skins?.forEach { m[$0] = E(e: $0, k: e.k, skins: nil) } } }
        return m
    }()
    func lookup(_ s: String) -> E? { byChar[s] }

    func search(_ q: String) -> [E] {
        let words = q.lowercased().split(separator: " ").map(String.init).filter { !$0.isEmpty }
        guard !words.isEmpty else { return [] }
        var starts: [E] = [], contains: [E] = []
        for c in cats {
            for e in c.items {
                let kw = e.k
                guard words.allSatisfy({ kw.contains($0) }) else { continue }
                if kw.hasPrefix(words[0]) || kw.contains(" " + words[0]) { starts.append(e) } else { contains.append(e) }
            }
        }
        return Array((starts + contains).prefix(80))
    }
}

/// Recently used emoji and chosen skin tones (kept in the keyboard's own storage, works without Full Access)
enum EmojiMemory {
    private static let d = UserDefaults.standard
    static let defaults = ["😂", "❤️", "😍", "🥹", "😭", "🙏", "👍", "🔥", "😊", "✨", "🥰", "😅", "💀", "🤣", "😘", "👀", "🎉", "💯", "😎", "🤔"]

    static var recents: [String] { d.stringArray(forKey: "recentEmoji") ?? [] }

    static func use(_ e: String) {
        var r = recents.filter { $0 != e }
        r.insert(e, at: 0)
        d.set(Array(r.prefix(32)), forKey: "recentEmoji")
    }

    static func skin(for base: String) -> String {
        (d.dictionary(forKey: "skinTone") as? [String: String])?[base] ?? base
    }

    static func setSkin(_ v: String, for base: String) {
        var m = (d.dictionary(forKey: "skinTone") as? [String: String]) ?? [:]
        m[base] = v
        d.set(m, forKey: "skinTone")
    }
}

protocol EmojiPanelDelegate: AnyObject {
    func emojiPicked(_ e: String)
    func emojiDelete(repeating: Bool)
    func emojiABC()
    func emojiSearch()
    func panelFeedback()
}

// MARK: Panel

final class EmojiPanel: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    weak var delegate: EmojiPanelDelegate?
    var palette = KBPalette.dark { didSet { applyPalette() } }

    private let data = EmojiData.shared
    private var recents: [String] = []
    private let search = UIButton(type: .custom)
    private let title = UILabel()
    private let layout = UICollectionViewFlowLayout()
    private lazy var grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
    private let bar = UIView()
    private let abc = UIButton(type: .custom)
    private let del = DeleteButton()
    private var catButtons: [UIButton] = []
    private var current = 0
    private var picker: SkinPicker?
    private var rows = 4
    /// How far iOS insets our view from the screen edge; positions below are measured in screen points
    var insetX: CGFloat = 0 { didSet { if insetX != oldValue { setNeedsLayout() } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        search.layer.cornerRadius = 20
        search.layer.cornerCurve = .continuous
        search.contentHorizontalAlignment = .left
        var sc = UIButton.Configuration.plain()
        sc.image = UIImage(systemName: "magnifyingglass", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium))
        sc.imagePadding = 6
        sc.title = "Search Emoji"
        sc.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12)
        search.configuration = sc
        search.addTarget(self, action: #selector(tapSearch), for: .touchUpInside)
        addSubview(search)

        title.font = .systemFont(ofSize: 12, weight: .semibold)
        addSubview(title)

        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        grid.backgroundColor = .clear
        grid.showsHorizontalScrollIndicator = false
        grid.dataSource = self
        grid.delegate = self
        grid.delaysContentTouches = false
        grid.register(EmojiCell.self, forCellWithReuseIdentifier: "e")
        let lp = UILongPressGestureRecognizer(target: self, action: #selector(longPress(_:)))
        lp.minimumPressDuration = 0.32
        grid.addGestureRecognizer(lp)
        addSubview(grid)

        addSubview(bar)
        abc.setTitle("ABC", for: .normal)
        abc.titleLabel?.font = .systemFont(ofSize: 16, weight: .regular)
        abc.layer.cornerRadius = 19
        abc.layer.cornerCurve = .circular
        del.layer.cornerRadius = 19
        abc.addTarget(self, action: #selector(tapABC), for: .touchUpInside)
        bar.addSubview(abc)
        let icons = ["clock"] + data.cats.map(\.icon)
        for (i, ic) in icons.enumerated() {
            let b = UIButton(type: .custom)
            b.setImage(UIImage(systemName: ic, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .regular)), for: .normal)
            b.tag = i
            b.layer.cornerRadius = 14
            b.addTarget(self, action: #selector(tapCat(_:)), for: .touchUpInside)
            bar.addSubview(b)
            catButtons.append(b)
        }
        del.onDelete = { [weak self] rep in self?.delegate?.emojiDelete(repeating: rep) }
        bar.addSubview(del)
        applyPalette()
    }
    required init?(coder: NSCoder) { fatalError() }

    func reloadRecents() {
        let r = EmojiMemory.recents
        recents = r.isEmpty ? EmojiMemory.defaults : r
        grid.reloadData()
    }

    private func applyPalette() {
        let p = palette
        search.backgroundColor = p.panelChip
        search.configuration?.baseForegroundColor = p.sub
        title.textColor = p.sub
        abc.setTitleColor(p.text, for: .normal)
        abc.backgroundColor = p.panelChip
        del.tintColor = p.text
        del.backgroundColor = p.panelChip
        paintCats()
        grid.reloadData()
    }

    private func paintCats() {
        for b in catButtons {
            let on = b.tag == current
            b.tintColor = on ? palette.text : palette.sub
            b.backgroundColor = on ? palette.panelChip.withAlphaComponent(0.16) : .clear
        }
        title.text = (current == 0 ? "Frequently Used" : data.cats[current - 1].name).uppercased()
    }

    /// Measured from the system emoji keyboard on iPhone Duo (screen points from the keyboard's top):
    /// search 9–49, four rows of 53.7 pt starting at 51.5, columns every 53.5 pt from x 8.75,
    /// bottom bar centred at 293 with ABC and delete in 38 pt pills.
    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, h = bounds.height
        let fw = w + 2 * insetX
        let sx = { (x: CGFloat) -> CGFloat in x - self.insetX }     // screen x → our x
        search.frame = CGRect(x: sx(22), y: 9, width: fw - 44, height: 40)
        title.isHidden = true
        let barC = min(293, h - 20)
        bar.frame = CGRect(x: 0, y: barC - 22, width: w, height: 44)
        let gy: CGFloat = 51.5
        let cellH = min(53.7, floor((barC - 26 - gy) / 4 * 10) / 10)
        rows = 4
        grid.frame = CGRect(x: 0, y: gy, width: w, height: cellH * 4)
        layout.sectionInset = UIEdgeInsets(top: 0, left: sx(8.75), bottom: 0, right: 8)
        layout.invalidateLayout()

        abc.frame = CGRect(x: sx(20), y: 3, width: 58, height: 38)
        del.frame = CGRect(x: sx(fw - 78), y: 3, width: 60, height: 38)
        let x0 = 106.7, x1 = fw - 106.3
        let step = (x1 - x0) / CGFloat(max(1, catButtons.count - 1))
        for (i, b) in catButtons.enumerated() {
            let cx = sx(x0 + CGFloat(i) * step)
            b.frame = CGRect(x: cx - 15, y: 7, width: 30, height: 30)
            b.layer.cornerRadius = 15
        }
    }

    // MARK: Grid

    func numberOfSections(in collectionView: UICollectionView) -> Int { data.cats.count + 1 }

    func collectionView(_ cv: UICollectionView, numberOfItemsInSection s: Int) -> Int {
        s == 0 ? recents.count : data.cats[s - 1].items.count
    }

    private func emoji(at ip: IndexPath) -> (shown: String, item: EmojiData.E?) {
        if ip.section == 0 { let e = recents[ip.item]; return (e, data.lookup(e)) }
        let it = data.cats[ip.section - 1].items[ip.item]
        return (it.skins == nil ? it.e : EmojiMemory.skin(for: it.e), it)
    }

    func collectionView(_ cv: UICollectionView, cellForItemAt ip: IndexPath) -> UICollectionViewCell {
        let c = cv.dequeueReusableCell(withReuseIdentifier: "e", for: ip) as! EmojiCell
        c.label.text = emoji(at: ip).shown
        c.label.font = .systemFont(ofSize: min(33, grid.bounds.height / CGFloat(rows) * 0.62))
        c.pressColor = palette.panelChip
        return c
    }

    func collectionView(_ cv: UICollectionView, layout l: UICollectionViewLayout, sizeForItemAt ip: IndexPath) -> CGSize {
        let h = grid.bounds.height / CGFloat(rows)
        return CGSize(width: 53.5 * h / 53.7, height: h)
    }

    func collectionView(_ cv: UICollectionView, didSelectItemAt ip: IndexPath) {
        delegate?.panelFeedback()
        delegate?.emojiPicked(emoji(at: ip).shown)
    }

    func scrollViewDidScroll(_ sv: UIScrollView) {
        let probe = CGPoint(x: sv.contentOffset.x + 24, y: 4)
        if let ip = grid.indexPathForItem(at: probe), ip.section != current {
            current = ip.section
            paintCats()
        }
    }

    @objc private func tapCat(_ b: UIButton) {
        guard b.tag < numberOfSections(in: grid), grid.numberOfItems(inSection: b.tag) > 0,
              let a = grid.layoutAttributesForItem(at: IndexPath(item: 0, section: b.tag)) else { return }
        let maxX = max(0, grid.contentSize.width - grid.bounds.width)
        grid.setContentOffset(CGPoint(x: min(maxX, a.frame.minX - layout.sectionInset.left), y: 0), animated: false)
        current = b.tag
        paintCats()
        delegate?.panelFeedback()
    }

    @objc private func tapABC() { delegate?.emojiABC() }
    @objc private func tapSearch() { delegate?.emojiSearch() }

    // MARK: Skin tones

    @objc private func longPress(_ g: UILongPressGestureRecognizer) {
        let pt = g.location(in: self)
        switch g.state {
        case .began:
            guard let ip = grid.indexPathForItem(at: g.location(in: grid)) else { return }
            let (shown, item) = emoji(at: ip)
            guard let item, let skins = item.skins ?? data.lookup(shown).flatMap({ $0.skins }),
                  let cell = grid.cellForItem(at: ip) else {
                delegate?.emojiPicked(shown)
                return
            }
            let base = ip.section == 0 ? (data.cats.flatMap(\.items).first { $0.skins?.contains(shown) == true }?.e ?? item.e) : item.e
            let rect = cell.convert(cell.bounds, to: self)
            let p = SkinPicker(base: base, options: [base] + skins, from: rect, width: bounds.width, palette: palette)
            addSubview(p)
            picker = p
            delegate?.panelFeedback()
        case .changed:
            picker?.select(atX: pt.x)
        case .ended:
            if let p = picker {
                if let v = p.choice {
                    EmojiMemory.setSkin(v, for: p.base)
                    delegate?.emojiPicked(v)
                    grid.reloadData()
                }
                p.removeFromSuperview(); picker = nil
            }
        default:
            picker?.removeFromSuperview(); picker = nil
        }
    }
}

final class EmojiCell: UICollectionViewCell {
    let label = UILabel()
    var pressColor: UIColor = .clear
    override init(frame: CGRect) {
        super.init(frame: frame)
        label.textAlignment = .center
        contentView.addSubview(label)
        contentView.layer.cornerRadius = 8
        contentView.layer.cornerCurve = .continuous
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() { super.layoutSubviews(); label.frame = contentView.bounds }
    override var isHighlighted: Bool { didSet { contentView.backgroundColor = isHighlighted ? pressColor : .clear } }
}

final class SkinPicker: UIView {
    let base: String
    private var labels: [UILabel] = []
    private let hl = UIView()
    private(set) var choice: String?
    private let cell: CGFloat = 44

    init(base: String, options: [String], from r: CGRect, width: CGFloat, palette p: KBPalette) {
        self.base = base
        let w = cell * CGFloat(options.count) + 12, h: CGFloat = 54
        var x = r.midX - w / 2
        x = max(4, min(width - 4 - w, x))
        super.init(frame: CGRect(x: x, y: max(0, r.minY - h - 2), width: w, height: h))
        backgroundColor = p.popup
        layer.cornerRadius = 14
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.35
        layer.shadowRadius = 6
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 14).cgPath
        hl.backgroundColor = p.blue
        hl.layer.cornerRadius = 9
        hl.isHidden = true
        addSubview(hl)
        for (i, o) in options.enumerated() {
            let l = UILabel(frame: CGRect(x: 6 + CGFloat(i) * cell, y: 5, width: cell, height: h - 10))
            l.text = o
            l.font = .systemFont(ofSize: 30)
            l.textAlignment = .center
            addSubview(l)
            labels.append(l)
        }
        isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { fatalError() }

    func select(atX x: CGFloat) {
        let i = Int((x - frame.minX - 6) / cell)
        guard i >= 0, i < labels.count else { hl.isHidden = true; choice = nil; return }
        hl.isHidden = false
        hl.frame = labels[i].frame.insetBy(dx: 1, dy: 0)
        choice = labels[i].text
    }
}

/// Delete that repeats while held, used on the emoji and paste panels
final class DeleteButton: UIControl {
    var onDelete: ((Bool) -> Void)?
    private let img = UIImageView()
    private var t: Timer?

    override init(frame: CGRect) {
        super.init(frame: frame)
        img.image = UIImage(systemName: "delete.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .regular))
        img.contentMode = .center
        addSubview(img)
        addTarget(self, action: #selector(down), for: .touchDown)
        addTarget(self, action: #selector(up), for: [.touchUpInside, .touchUpOutside, .touchCancel])
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() { super.layoutSubviews(); img.frame = bounds }
    override func tintColorDidChange() { super.tintColorDidChange(); img.tintColor = tintColor }

    @objc private func down() {
        onDelete?(false)
        t = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
            self?.t = Timer.scheduledTimer(withTimeInterval: 0.09, repeats: true) { [weak self] _ in self?.onDelete?(true) }
        }
    }
    @objc private func up() { t?.invalidate(); t = nil }
}

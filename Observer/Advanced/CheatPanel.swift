import UIKit

/// 作战面板（自有界面）：分栏 透视 / 自瞄 / 物资 / 调整
final class CheatPanel: UIViewController {

    private let overlay: ESPOverlayView
    private let runtime = CheatRuntime.shared

    // 头部
    private let titleLabel = UILabel()
    private let closeButton = UIButton(type: .system)

    // 状态条
    private let statusCard = Card()
    private let statusMain = UILabel()
    private let statusPid = UILabel()
    private let statusFps = UILabel()

    // 分栏
    private let tabStrip = UIView()
    private var tabButtons: [UIButton] = []
    private let tabNames = ["透视", "自瞄", "物资", "调整", "扫描", "调试"]
    private var currentTab = 0

    // 页面
    private let pages = [UIView(), UIView(), UIView(), UIView(), UIView(), UIView()]
    private let pageScroll = UIScrollView()

    // 底部
    private let runButton = UIButton(type: .system)

    // 透视页控件
    private let swBox = SwitchRow(title: "人物方框", subtitle: "包围盒 + 四角", isOn: true)
    private let swName = SwitchRow(title: "角色名称", subtitle: "PlayerState 名字", isOn: true)
    private let swDist = SwitchRow(title: "距离", subtitle: "米制显示", isOn: true)
    private let swHP = SwitchRow(title: "血量条", subtitle: "左侧竖条 + 护甲", isOn: true)
    private let swWeapon = SwitchRow(title: "武器名", subtitle: "当前手持", isOn: true)
    private let swBone = SwitchRow(title: "骨骼连线", subtitle: "需要骨骼偏移", isOn: false)
    private let slDrawDist = SliderRow(title: "绘制距离", min: 50, max: 800, value: 400, format: "%.0f m")

    // 自瞄页控件
    private let swAim = SwitchRow(title: "自瞄", subtitle: "写入 ControlRotation", isOn: false)
    private let swADS = SwitchRow(title: "开镜触发", subtitle: "ADS 期间锁定", isOn: true)
    private let swFire = SwitchRow(title: "开火触发", subtitle: "开火瞬间锁定", isOn: true)
    private let slFov = SliderRow(title: "锁定范围", min: 5, max: 90, value: 35, format: "%.0f°")
    private let slSmooth = SliderRow(title: "平滑", min: 0.02, max: 0.95, value: 0.35, format: "%.2f")
    private let slPredict = SliderRow(title: "预判", min: 0, max: 1, value: 0, format: "%.2f")

    // 物资页
    private let swItems = SwitchRow(title: "物资表", subtitle: "地面掉落 / 容器", isOn: true)
    private var kindChips: [UIButton] = []
    private let slItemDist = SliderRow(title: "物资距离", min: 20, max: 300, value: 120, format: "%.0f m")
    private var hiddenKinds: Set<ItemKind> = []

    // 调整页
    private let swTweak = SwitchRow(title: "数值调整", subtitle: "写入 pawn 参数", isOn: false)
    private let slAdsScale = SliderRow(title: "开镜倍率", min: 0.2, max: 3, value: 1, format: "%.2f×")
    private let slFireScale = SliderRow(title: "射速倍率", min: 0.2, max: 3, value: 1, format: "%.2f×")
    private let tipLabel = UILabel()

    // 扫描页
    private let scanButton = UIButton(type: .system)
    private let saveButton = UIButton(type: .system)
    private let scanProgress = UIProgressView(progressViewStyle: .default)
    private let scanStatus = UILabel()
    private var scanLabels = [UILabel]()
    private var scanner: OffsetScanner?

    // 调试页
    private let logView = UITextView()
    private let diagButton = UIButton(type: .system)
    private let saveLogButton = UIButton(type: .system)
    private let clearLogButton = UIButton(type: .system)
    private let pickProcessButton = UIButton(type: .system)
    private let kernelButton = UIButton(type: .system)
    private let bgScanButton = UIButton(type: .system)
    private var bgTaskID: UIBackgroundTaskIdentifier = .invalid

    init(overlay: ESPOverlayView) {
        self.overlay = overlay
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - 生命周期

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.bg

        titleLabel.text = "作战面板"
        titleLabel.font = Theme.font(22, .bold)
        titleLabel.textColor = Theme.ink

        closeButton.setTitle("关闭", for: .normal)
        closeButton.titleLabel?.font = Theme.font(13, .semibold)
        closeButton.tintColor = Theme.dim
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)

        // 状态
        statusCard.backgroundColor = Theme.panel
        statusMain.font = Theme.font(13, .semibold)
        statusMain.textColor = Theme.ink
        statusMain.text = "未连接"
        statusPid.font = Theme.mono(10, .regular)
        statusPid.textColor = Theme.dim
        statusPid.text = "pid —"
        statusFps.font = Theme.mono(10, .regular)
        statusFps.textColor = Theme.dim
        statusFps.text = "— fps"
        [statusMain, statusPid, statusFps].forEach { statusCard.addSubview($0) }

        // 分栏
        tabStrip.backgroundColor = Theme.panel
        tabStrip.layer.cornerRadius = 14
        tabStrip.layer.cornerCurve = .continuous
        for (i, n) in tabNames.enumerated() {
            let b = UIButton(type: .system)
            b.tag = i
            b.setTitle(n, for: .normal)
            b.titleLabel?.font = Theme.font(13, .semibold)
            b.addTarget(self, action: #selector(tabTapped(_:)), for: .touchUpInside)
            tabStrip.addSubview(b)
            tabButtons.append(b)
        }

        pageScroll.showsVerticalScrollIndicator = false
        pages.forEach { $0.backgroundColor = .clear }
        pages.forEach { pageScroll.addSubview($0) }

        buildPerspectivePage()
        buildAimPage()
        buildItemPage()
        buildTweakPage()
        buildScanPage()
        buildDebugPage()

        runButton.setTitle("启动", for: .normal)
        runButton.titleLabel?.font = Theme.font(15, .bold)
        runButton.backgroundColor = Theme.mint
        runButton.tintColor = UIColor(red: 0.02, green: 0.08, blue: 0.06, alpha: 1)
        runButton.layer.cornerRadius = 18
        runButton.layer.cornerCurve = .continuous
        runButton.addTarget(self, action: #selector(toggleRun), for: .touchUpInside)

        [titleLabel, closeButton, statusCard, tabStrip, pageScroll, runButton].forEach { view.addSubview($0) }

        bindRuntime()
        selectTab(0)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let w = view.bounds.width
        let h = view.bounds.height
        let safeTop = view.safeAreaInsets.top
        let safeBottom = view.safeAreaInsets.bottom

        titleLabel.frame = CGRect(x: 20, y: safeTop + 10, width: w - 120, height: 30)
        closeButton.frame = CGRect(x: w - 66, y: safeTop + 14, width: 46, height: 26)

        statusCard.frame = CGRect(x: 18, y: safeTop + 50, width: w - 36, height: 64)
        statusMain.frame = CGRect(x: 14, y: 10, width: w - 64, height: 18)
        statusPid.frame = CGRect(x: 14, y: 32, width: 150, height: 14)
        statusFps.frame = CGRect(x: 170, y: 32, width: w - 200, height: 14)

        tabStrip.frame = CGRect(x: 18, y: safeTop + 122, width: w - 36, height: 40)
        let tw = (w - 36) / 6
        for (i, b) in tabButtons.enumerated() {
            b.frame = CGRect(x: CGFloat(i) * tw, y: 0, width: tw, height: 40)
        }

        let pageTop = safeTop + 174
        let pageBottom = h - safeBottom - 78
        pageScroll.frame = CGRect(x: 0, y: pageTop, width: w, height: pageBottom - pageTop)
        let pageH = pageBottom - pageTop
        for p in pages {
            p.frame = CGRect(x: 0, y: 0, width: w, height: max(pageH, p.subviews.last?.frame.maxY ?? pageH))
        }
        let contentH = max(pageH, pages[currentTab].subviews.map { $0.frame.maxY }.max() ?? pageH)
        pageScroll.contentSize = CGSize(width: w, height: contentH)

        runButton.frame = CGRect(x: 18, y: h - safeBottom - 64, width: w - 36, height: 52)
    }

    // MARK: - 页面构建

    private func buildPerspectivePage() {
        let page = pages[0]
        let w = UIScreen.main.bounds.width - 36
        let card = Card(radius: 20)
        card.frame = CGRect(x: 18, y: 0, width: w, height: 372)
        page.addSubview(card)

        let rows: [(SwitchRow, CGFloat)] = [(swBox, 8), (swName, 60), (swDist, 112),
                                            (swHP, 164), (swWeapon, 216), (swBone, 268)]
        for (r, y) in rows {
            r.frame = CGRect(x: 14, y: y, width: w - 28, height: 52)
            card.addSubview(r)
        }
        slDrawDist.frame = CGRect(x: 14, y: 322, width: w - 28, height: 44)
        card.addSubview(slDrawDist)

        swBox.onChange = { [weak self] in self?.overlay.showBox = $0 }
        swName.onChange = { [weak self] in self?.overlay.showName = $0 }
        swDist.onChange = { [weak self] in self?.overlay.showDistance = $0 }
        swHP.onChange = { [weak self] in self?.overlay.showHealth = $0 }
        swWeapon.onChange = { [weak self] in self?.overlay.showWeapon = $0 }
        swBone.onChange = { [weak self] on in
            self?.overlay.showBones = on
            self?.runtime.boneEnabled = on
            self?.runtime.esp?.boneEnabled = on
        }
        slDrawDist.onChange = { [weak self] (v: CGFloat) in
            self?.runtime.maxDistance = Double(v)
            self?.runtime.esp?.maxDistance = Double(v)
        }
    }

    private func buildAimPage() {
        let page = pages[1]
        let w = UIScreen.main.bounds.width - 36
        let card = Card(radius: 20)
        card.frame = CGRect(x: 18, y: 0, width: w, height: 340)
        page.addSubview(card)

        let rows: [(SwitchRow, CGFloat)] = [(swAim, 8), (swADS, 60), (swFire, 112)]
        for (r, y) in rows {
            r.frame = CGRect(x: 14, y: y, width: w - 28, height: 52)
            card.addSubview(r)
        }
        slFov.frame = CGRect(x: 14, y: 168, width: w - 28, height: 44)
        slSmooth.frame = CGRect(x: 14, y: 216, width: w - 28, height: 44)
        slPredict.frame = CGRect(x: 14, y: 264, width: w - 28, height: 44)
        [slFov, slSmooth, slPredict].forEach { card.addSubview($0) }

        let note = UILabel(frame: CGRect(x: 14, y: 312, width: w - 28, height: 20))
        note.text = "预判按弹速补偿移动目标，0 = 不预判"
        note.font = Theme.font(10, .regular)
        note.textColor = Theme.faint
        card.addSubview(note)

        swAim.onChange = { [weak self] on in
            self?.runtime.aimEnabled = on
            self?.runtime.aim?.enabled = on
        }
        swADS.onChange = { [weak self] on in
            self?.runtime.aimOnADS = on
            self?.runtime.aim?.aimOnADS = on
        }
        swFire.onChange = { [weak self] on in
            self?.runtime.aimOnFire = on
            self?.runtime.aim?.aimOnFire = on
        }
        slFov.onChange = { [weak self] (v: CGFloat) in
            self?.runtime.fovDegrees = Double(v)
            self?.runtime.aim?.fovDegrees = Double(v)
        }
        slSmooth.onChange = { [weak self] (v: CGFloat) in
            self?.runtime.smooth = Double(v)
            self?.runtime.aim?.smooth = Double(v)
        }
        slPredict.onChange = { [weak self] (v: CGFloat) in
            self?.runtime.prediction = Double(v)
            self?.runtime.aim?.prediction = Double(v)
        }
    }

    private func buildItemPage() {
        let page = pages[2]
        let w = UIScreen.main.bounds.width - 36
        let card = Card(radius: 20)
        card.frame = CGRect(x: 18, y: 0, width: w, height: 300)
        page.addSubview(card)

        swItems.frame = CGRect(x: 14, y: 8, width: w - 28, height: 52)
        card.addSubview(swItems)

        // 类型筛选胶囊
        let kinds = ItemKind.allCases
        var x: CGFloat = 14
        var y: CGFloat = 68
        for k in kinds {
            let b = UIButton(type: .system)
            b.setTitle(k.rawValue, for: .normal)
            b.titleLabel?.font = Theme.font(11, .semibold)
            b.tag = kinds.firstIndex(of: k) ?? 0
            b.layer.cornerRadius = 12
            b.layer.borderWidth = 1
            b.addTarget(self, action: #selector(kindTapped(_:)), for: .touchUpInside)
            let width = CGFloat(k.rawValue.count) * 13 + 26
            if x + width > w - 14 { x = 14; y += 38 }
            b.frame = CGRect(x: x, y: y, width: width, height: 30)
            b.backgroundColor = k.color.withAlphaComponent(0.16)
            b.layer.borderColor = k.color.withAlphaComponent(0.45).cgColor
            b.setTitleColor(k.color, for: .normal)
            card.addSubview(b)
            kindChips.append(b)
            x += width + 8
        }

        slItemDist.frame = CGRect(x: 14, y: 170, width: w - 28, height: 44)
        card.addSubview(slItemDist)

        swItems.onChange = { [weak self] on in
            self?.overlay.showItems = on
            self?.runtime.itemsEnabled = on
            self?.runtime.esp?.itemESP.enabled = on
        }
        slItemDist.onChange = { [weak self] (v: CGFloat) in
            self?.runtime.esp?.itemESP.maxDistance = Double(v)
        }
    }

    private func buildTweakPage() {
        let page = pages[3]
        let w = UIScreen.main.bounds.width - 36
        let card = Card(radius: 20)
        card.frame = CGRect(x: 18, y: 0, width: w, height: 268)
        page.addSubview(card)

        swTweak.frame = CGRect(x: 14, y: 8, width: w - 28, height: 52)
        card.addSubview(swTweak)
        slAdsScale.frame = CGRect(x: 14, y: 68, width: w - 28, height: 44)
        slFireScale.frame = CGRect(x: 14, y: 116, width: w - 28, height: 44)
        [slAdsScale, slFireScale].forEach { card.addSubview($0) }

        tipLabel.text = "倍率 1.0 为原值；数值越小越快。写入前会备份原值，停止时自动还原。"
        tipLabel.numberOfLines = 3
        tipLabel.font = Theme.font(10, .regular)
        tipLabel.textColor = Theme.faint
        tipLabel.frame = CGRect(x: 14, y: 168, width: w - 28, height: 54)
        card.addSubview(tipLabel)

        swTweak.onChange = { [weak self] on in
            self?.runtime.tweakEnabled = on
            self?.runtime.tweaks?.enabled = on
        }
        slAdsScale.onChange = { [weak self] (v: CGFloat) in
            self?.runtime.adsScale = Double(v)
            self?.runtime.tweaks?.adsScale = Double(v)
        }
        slFireScale.onChange = { [weak self] (v: CGFloat) in
            self?.runtime.fireScale = Double(v)
            self?.runtime.tweaks?.fireScale = Double(v)
        }
    }

    // MARK: - 扫描页

    private func buildScanPage() {
        let page = pages[4]
        let w = UIScreen.main.bounds.width - 36
        let card = Card(radius: 20)
        card.frame = CGRect(x: 18, y: 0, width: w, height: 340)
        page.addSubview(card)

        let tip = UILabel(frame: CGRect(x: 14, y: 12, width: w - 28, height: 58))
        tip.numberOfLines = 3
        tip.text = "扫描目标进程内存，自动定位 GNames / GObjects / GWorld。需先「启动」完成 attach（需 task_for_pid 权限），建议进到对局内再扫。"
        tip.font = Theme.font(10.5, .regular)
        tip.textColor = Theme.faint
        card.addSubview(tip)

        scanProgress.frame = CGRect(x: 14, y: 76, width: w - 28, height: 3)
        scanProgress.progressTintColor = Theme.mint
        scanProgress.trackTintColor = UIColor(white: 1, alpha: 0.10)
        scanProgress.progress = 0
        card.addSubview(scanProgress)

        scanStatus.text = "待机"
        scanStatus.font = Theme.mono(11, .regular)
        scanStatus.textColor = Theme.dim
        scanStatus.frame = CGRect(x: 14, y: 86, width: w - 28, height: 18)
        card.addSubview(scanStatus)

        scanButton.setTitle("开始扫描", for: .normal)
        scanButton.titleLabel?.font = Theme.font(14, .bold)
        scanButton.setTitleColor(UIColor(red: 0.02, green: 0.08, blue: 0.06, alpha: 1), for: .normal)
        scanButton.backgroundColor = Theme.mint
        scanButton.layer.cornerRadius = 14
        let halfW = (w - 36) / 2
        scanButton.frame = CGRect(x: 14, y: 112, width: halfW, height: 42)
        scanButton.addTarget(self, action: #selector(startScan), for: .touchUpInside)
        card.addSubview(scanButton)

        bgScanButton.setTitle("后台扫描", for: .normal)
        bgScanButton.titleLabel?.font = Theme.font(13, .semibold)
        bgScanButton.setTitleColor(Theme.mint, for: .normal)
        bgScanButton.layer.borderWidth = 1
        bgScanButton.layer.borderColor = Theme.mint.withAlphaComponent(0.5).cgColor
        bgScanButton.layer.cornerRadius = 14
        bgScanButton.frame = CGRect(x: 14 + halfW + 8, y: 112, width: halfW, height: 42)
        bgScanButton.addTarget(self, action: #selector(startBackgroundScan), for: .touchUpInside)
        card.addSubview(bgScanButton)

        for i in 0..<3 {
            let l = UILabel(frame: CGRect(x: 14, y: 168 + CGFloat(i) * 34, width: w - 28, height: 22))
            l.font = Theme.mono(11, .regular)
            l.textColor = i == 0 ? Theme.ink : Theme.dim
            l.text = ["GNames  —", "GObjects  —", "GWorld  —"][i]
            card.addSubview(l)
            scanLabels.append(l)
        }

        saveButton.setTitle("保存并应用", for: .normal)
        saveButton.titleLabel?.font = Theme.font(13, .semibold)
        saveButton.setTitleColor(Theme.mint, for: .normal)
        saveButton.layer.cornerRadius = 13
        saveButton.layer.borderWidth = 1
        saveButton.layer.borderColor = Theme.mint.withAlphaComponent(0.4).cgColor
        saveButton.frame = CGRect(x: 14, y: 282, width: w - 28, height: 40)
        saveButton.isEnabled = false
        saveButton.addTarget(self, action: #selector(saveOffsets), for: .touchUpInside)
        card.addSubview(saveButton)
    }

    @objc private func startBackgroundScan() {
        guard let proc = runtime.proc else {
            scanStatus.text = "请先「启动」完成 attach"
            return
        }
        bgTaskID = UIApplication.shared.beginBackgroundTask(withName: "obs-bg-scan") { [weak self] in
            self?.endBackgroundTask()
        }
        scanStatus.text = "立即开始：现在切到游戏，持续重试 18 秒"
        Diag.shared.log("后台持续扫描开始", tag: "⏱")

        let s = OffsetScanner(proc: proc)
        scanner = s
        scanButton.isEnabled = false
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let deadline = Date().addingTimeInterval(18)
            var attempt = 0
            var hits: [OffsetScanner.Hit] = []
            while Date() < deadline {
                // 剩余后台时间不足 4 秒就收手，避免 watchdog 杀进程
                if UIApplication.shared.backgroundTimeRemaining < 4.0 { break }
                attempt += 1
                let probe = s.probeSignals(limitBytes: 16 << 20)
                let got = !(probe.contains("http=0") && probe.contains("tencent=0"))
                Diag.shared.log("后台第 \(attempt) 轮: \(probe)", tag: "⏱")
                DispatchQueue.main.async {
                    self?.scanStatus.text = "第 \(attempt) 轮 · \(probe)"
                }
                if got {
                    hits = s.scanAll()
                    break
                }
                Thread.sleep(forTimeInterval: 0.6)
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.endBackgroundTask()
                self.scanButton.isEnabled = true
                if !hits.isEmpty {
                    self.scanStatus.text = "后台扫描成功，命中 \(hits.count) 项"
                    for (idx, l) in self.scanLabels.enumerated() where idx < hits.count {
                        l.text = "\(hits[idx].phase.rawValue)  0x\(String(hits[idx].address, radix: 16))  \(hits[idx].confidence)%"
                        l.textColor = Theme.ink
                    }
                    self.saveButton.isEnabled = true
                } else {
                    self.scanStatus.text = "后台扫描未命中（\(attempt) 轮）· 游戏始终未回到前台"
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            self?.endBackgroundTask()
        }
    }

    private func endBackgroundTask() {
        if bgTaskID != .invalid {
            UIApplication.shared.endBackgroundTask(bgTaskID)
            bgTaskID = .invalid
            Diag.shared.log("后台任务已结束", tag: "⏱")
        }
    }

    @objc private func startScan() {
        guard let proc = runtime.proc else {
            scanStatus.text = "请先点底部「启动」完成 attach"
            return
        }
        let s = OffsetScanner(proc: proc)
        scanner = s
        scanButton.isEnabled = false
        saveButton.isEnabled = false
        scanProgress.progress = 0
        scanStatus.text = "扫描中…"

        s.progress = { [weak self] p, phase in
            DispatchQueue.main.async {
                self?.scanProgress.progress = Float(p)
                self?.scanStatus.text = "\(phase.rawValue)  \(Int(p * 100))%"
            }
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let hits = s.scanAll()
            DispatchQueue.main.async {
                self.scanButton.isEnabled = true
                if hits.isEmpty {
                    self.scanStatus.text = "未找到，正在探测引擎特征…"
                    DispatchQueue.global(qos: .userInitiated).async {
                        let probe = s.probeSignals() + " · " + s.regionStats()
                        let mods = (CheatRuntime.shared.proc?.images() ?? []).prefix(6)
                            .map { ($0.path as NSString).lastPathComponent }
                            .joined(separator: ", ")
                        Diag.shared.log("扫描无结果 · 特征探测[\(probe)] · 模块[\(mods)]", tag: "🔍")
                        DispatchQueue.main.async {
                            self.scanStatus.text = "未找到 · \(probe)"
                            self.logView.text = "特征探测: \(probe)\n目标模块: \(mods)\n\n-> 把这两行发给我即可定位"
                        }
                    }
                    return
                }
                self.scanStatus.text = "完成，命中 \(hits.count) 项"
                for (i, l) in self.scanLabels.enumerated() {
                    if i < hits.count {
                        let h = hits[i]
                        l.text = "\(h.phase.rawValue)  0x\(String(h.address, radix: 16))  \(h.confidence)%"
                        l.textColor = Theme.ink
                    }
                }
                self.saveButton.isEnabled = true
            }
        }
    }

    @objc private func saveOffsets() {
        scanner?.save()
        scanStatus.text = "已保存，下次启动自动加载"
        saveButton.isEnabled = false
    }
    // MARK: - 调试页

    private func buildDebugPage() {
        let page = pages[5]
        let w = UIScreen.main.bounds.width - 36
        let card = Card(radius: 20)
        card.frame = CGRect(x: 18, y: 0, width: w, height: 300)
        page.addSubview(card)

        logView.frame = CGRect(x: 10, y: 10, width: w - 20, height: 196)
        logView.backgroundColor = UIColor(white: 0.02, alpha: 0.65)
        logView.layer.cornerRadius = 12
        logView.textColor = UIColor(red: 0.72, green: 0.95, blue: 0.85, alpha: 1)
        logView.font = UIFont.monospacedSystemFont(ofSize: 9.5, weight: .regular)
        logView.isEditable = false
        logView.text = "点「自检」开始逐级检查\n日志同时写入 Documents/observer.log"
        card.addSubview(logView)

        let bw = (w - 20 - 24) / 5
        let buttons: [(UIButton, String, Selector, CGFloat)] = [
            (diagButton, "自检", #selector(runDiagnostics), 10),
            (kernelButton, "内核", #selector(runKernel), 10 + bw + 6),
            (pickProcessButton, "选进程", #selector(pickProcess), 10 + (bw + 6) * 2),
            (saveLogButton, "日志", #selector(showLogPath), 10 + (bw + 6) * 3),
            (clearLogButton, "清空", #selector(clearLog), 10 + (bw + 6) * 4)
        ]
        for (b, title, sel, x) in buttons {
            b.setTitle(title, for: .normal)
            b.titleLabel?.font = Theme.font(12, .semibold)
            b.setTitleColor(Theme.mint, for: .normal)
            b.layer.cornerRadius = 12
            b.layer.borderWidth = 1
            b.layer.borderColor = Theme.mint.withAlphaComponent(0.35).cgColor
            b.frame = CGRect(x: x, y: 216, width: bw, height: 36)
            b.addTarget(self, action: sel, for: .touchUpInside)
            card.addSubview(b)
        }

        let hint = UILabel(frame: CGRect(x: 10, y: 260, width: w - 20, height: 30))
        hint.numberOfLines = 2
        hint.text = "自检顺序：attach → GNames → GObjects → 类名 → GWorld → POV → 实体 → 投影 → ControlRotation"
        hint.font = Theme.font(9.5, .regular)
        hint.textColor = Theme.faint
        card.addSubview(hint)
    }

    @objc private func runDiagnostics() {
        guard let proc = runtime.proc else {
            logView.text = "未连接：先回「透视」页点底部启动，attach 成功后再自检"
            return
        }
        logView.text = "自检中…"
        DispatchQueue.global(qos: .userInitiated).async {
            _ = Diagnostics.runAndLog(proc: proc)
            DispatchQueue.main.async {
                self.logView.text = Diag.shared.text()
                self.logView.scrollRangeToVisible(NSRange(location: self.logView.text.count - 1, length: 1))
            }
        }
    }

    @objc private func runKernel() {
        let fmt = DateFormatter()
        fmt.dateFormat = "HH:mm:ss"
        let t0 = fmt.string(from: Date())
        logView.text = "[\(t0)] 内核按钮已触发，正在执行 exploit…\n（可能重启设备，请等 20 秒）"
        Diag.shared.log("内核按钮触发", tag: "🧠")

        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self = self else { return }
            if self.logView.text?.contains("已触发") == true {
                self.logView.text = "[\(t0)] 20 秒无返回 —— exploit 卡住。\n强制退出重开再试；仍卡住说明该内核不兼容。"
            }
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let msg = KernelBridge.initialize()
            DispatchQueue.main.async {
                self.logView.text = "[\(t0)] \(msg)"
                Diag.shared.log(msg, tag: "🧠")
            }
        }
    }

    @objc private func pickProcess() {
        logView.text = "正在探测进程（逐个尝试 attach，约 10 秒）…"
        DispatchQueue.global(qos: .userInitiated).async {
            let list = ProcessProbe.snapshot()
            DispatchQueue.main.async { self.presentProcessList(list) }
        }
    }

    private func presentProcessList(_ list: [ProbeEntry]) {
        guard !list.isEmpty else {
            logView.text = """
            可 attach 的进程 0 个。
            → 说明缺 task_for_pid 权限：TrollStore 安装时必须保留 entitlement
              task_for_pid-allow / com.apple.private.cs.debugger
            重新编译并重装一次，或在 TrollStore 里删除后重新安装。
            """
            return
        }

        let gameKeys = ["dfm", "delta", "tmgp", "tencent", "arena", "breakout", "proxima"]
        let games = ProcessProbe.match(list, keywords: gameKeys)
        let ordered = games + list.filter { e in !games.contains(where: { $0.pid == e.pid }) }

        logView.text = "可读进程 \(list.count) 个，疑似游戏 \(games.count) 个\n"
            + ordered.prefix(12).map { "\($0.pid)\t\($0.shortName)" }.joined(separator: "\n")

        let sheet = UIAlertController(title: "选择目标进程",
                                      message: "共 \(list.count) 个可读",
                                      preferredStyle: .actionSheet)
        for e in ordered.prefix(25) {
            sheet.addAction(UIAlertAction(title: "\(e.shortName)   pid \(e.pid)", style: .default) { [weak self] _ in
                self?.runtime.targetPid = e.pid
                self?.runtime.targetBundleID = e.path
                self?.logView.text = "已选: \(e.path)\npid \(e.pid)。回「透视」页点底部启动"
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = pickProcessButton
            pop.sourceRect = pickProcessButton.bounds
        }
        present(sheet, animated: true)
    }

    @objc private func showLogPath() {
        let alert = UIAlertController(title: "日志路径", message: Diag.shared.logPath, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好", style: .default))
        present(alert, animated: true)
    }

    @objc private func clearLog() {
        Diag.shared.clear()
        logView.text = "已清空"
    }
    // MARK: - 交互

    @objc private func tabTapped(_ sender: UIButton) {
        selectTab(sender.tag)
    }

    private func selectTab(_ index: Int) {
        currentTab = index
        for (i, b) in tabButtons.enumerated() {
            let on = (i == index)
            b.setTitleColor(on ? Theme.mint : Theme.dim, for: .normal)
            b.backgroundColor = on ? Theme.mint.withAlphaComponent(0.12) : .clear
            b.layer.cornerRadius = 12
        }
        for (i, p) in pages.enumerated() {
            p.isHidden = (i != index)
        }
        pageScroll.setContentOffset(.zero, animated: false)
        if index == 5 { logView.text = Diag.shared.text() }
        view.setNeedsLayout()
    }

    @objc private func kindTapped(_ sender: UIButton) {
        let kinds = ItemKind.allCases
        guard sender.tag < kinds.count else { return }
        let k = kinds[sender.tag]
        if hiddenKinds.contains(k) {
            hiddenKinds.remove(k)
        } else {
            hiddenKinds.insert(k)
        }
        let on = !hiddenKinds.contains(k)
        sender.backgroundColor = on ? k.color.withAlphaComponent(0.16) : UIColor(white: 1, alpha: 0.05)
        sender.layer.borderColor = (on ? k.color.withAlphaComponent(0.45) : Theme.stroke).cgColor
        sender.setTitleColor(on ? k.color : Theme.faint, for: .normal)

        runtime.itemKinds = Set(ItemKind.allCases).subtracting(hiddenKinds)
        runtime.esp?.itemESP.kindFilter = runtime.itemKinds
    }

    @objc private func toggleRun() {
        if runtime.running {
            runtime.stop()
            statusMain.text = "已停止"
            runButton.setTitle("启动", for: .normal)
            overlay.snapshot = ESPSnapshot()
            return
        }
        let msg = runtime.start()
        statusMain.text = msg
        statusPid.text = "pid \(runtime.pid)"
        runButton.setTitle("停止", for: .normal)
        // 注入模式下绝不能再建 FrontBoard 场景：会直接把宿主进程杀掉
        if runtime.running && !runtime.selfMode {
            _ = OBROverlay.shared.attach(toBundleID: runtime.targetBundleID)
            OBROverlay.shared.setOverlayView(overlay)
        }
    }

    @objc private func closeTapped() {
        dismiss(animated: true)
    }

    // MARK: - 绑定

    private func bindRuntime() {
        let previousTick = runtime.onTick
        runtime.onTick = { [weak self] snap, locked in
            previousTick?(snap, locked)
            guard let self = self else { return }
            self.overlay.snapshot = snap
            self.overlay.lockedAddress = locked

            let radius = CGFloat(self.runtime.fovDegrees) * self.overlay.bounds.height / 90.0
            self.overlay.fovRadius = self.runtime.aimEnabled ? radius : 0
            self.statusFps.text = String(format: "%.0f fps · %d人 / %d物",
                                         self.runtime.fps, snap.players.count, snap.items.count)
        }
    }
}













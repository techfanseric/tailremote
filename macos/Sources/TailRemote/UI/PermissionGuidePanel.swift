import AppKit
import CoreGraphics

@MainActor
private final class PermissionGuideDragView: NSImageView, NSDraggingSource {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let url = Bundle.main.bundleURL as NSURL? else { return }
        let item = NSDraggingItem(pasteboardWriter: url)
        item.setDraggingFrame(bounds, contents: image)
        let session = beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        session.draggingFormation = .none
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        [.copy, .generic]
    }
}

@MainActor
final class PermissionGuidePanel: NSPanel {
    private var permissionKind = "screen"
    private var tracker: Timer?
    private let titleLabel = HubTheme.makeLabel("", size: 15, weight: .semibold)
    private let instructionLabel = HubTheme.makeLabel("", size: 12.5, color: .secondaryLabelColor, singleLine: false)
    private let targetLabel = HubTheme.makeLabel("", size: 12, weight: .medium, color: .controlAccentColor)
    private let dragIcon = PermissionGuideDragView()
    private let closeButton = NSButton(title: "×", target: nil, action: nil)
    private let settingsButton = ModernButton(variant: .secondary, compact: true, title: "")

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 158),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isMovableByWindowBackground = true
        contentView = makeContentView()
        setContentSize(NSSize(width: 260, height: 158))
        closeButton.isBordered = false
        closeButton.font = NSFont.systemFont(ofSize: 18, weight: .regular)
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.toolTip = "Close"
        closeButton.target = self
        closeButton.action = #selector(closeGuide)
        settingsButton.onClick = { [weak self] in
            guard let self else { return }
            PlatformPermissions.openSettings(self.permissionKind)
            self.orderFrontRegardless()
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(languageDidChange),
            name: AppLanguage.didChangeNotification,
            object: nil
        )
    }

    deinit {
        tracker?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    func show(kind: String) {
        guard kind == "screen" || kind == "control" else { return }
        permissionKind = kind
        updateCopy()
        reposition()
        orderFrontRegardless()
        tracker?.invalidate()
        tracker = Timer.scheduledTimer(withTimeInterval: 0.18, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.isGranted { self.closeGuide() }
                else { self.reposition() }
            }
        }
    }

    override func close() {
        tracker?.invalidate()
        tracker = nil
        super.close()
    }

    @objc private func closeGuide() { close() }

    @objc private func languageDidChange() { updateCopy() }

    private var isGranted: Bool {
        let status = PlatformPermissions.status()
        return status[permissionKind] == true
    }

    private func localized(_ english: String, _ chinese: String) -> String {
        AppLanguage.shared.resolvedCode.hasPrefix("zh") ? chinese : english
    }

    private func updateCopy() {
        let isScreen = permissionKind == "screen"
        titleLabel.stringValue = localized("Grant TailRemote permission", "授予 TailRemote 权限")
        instructionLabel.stringValue = isScreen
            ? localized(
                "Drag the TailRemote icon into the Screen Recording list, then turn it on.",
                "将 TailRemote 图标拖到“屏幕录制”列表中，然后打开开关。"
            )
            : localized(
                "Drag the TailRemote icon into the Accessibility list, then turn it on.",
                "将 TailRemote 图标拖到“辅助功能”列表中，然后打开开关。"
            )
        targetLabel.stringValue = isScreen
            ? localized("Target · Screen Recording", "目标 · 屏幕录制")
            : localized("Target · Accessibility", "目标 · 辅助功能")
        settingsButton.configure(title: localized("Open System Settings", "打开系统设置"))
        closeButton.toolTip = localized("Close", "关闭")
    }

    private func makeContentView() -> NSView {
        let card = ThemedView(style: .card(hasShadow: false))
        card.wantsLayer = true
        card.layer?.cornerRadius = 14
        card.layer?.cornerCurve = .continuous
        card.layer?.borderWidth = 1
        card.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.7).cgColor

        dragIcon.image = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        dragIcon.imageScaling = .scaleProportionallyUpOrDown
        dragIcon.toolTip = localized("Drag this icon", "拖动此图标")
        dragIcon.setContentHuggingPriority(.required, for: .horizontal)
        dragIcon.setContentCompressionResistancePriority(.required, for: .horizontal)
        dragIcon.pinSize(width: 34, height: 34)

        let hint = HubTheme.makeLabel(
            localized("Drag this icon", "拖动这个图标"),
            size: 10,
            color: .secondaryLabelColor
        )
        let iconStack = HubTheme.makeStack([dragIcon, hint], orientation: .vertical, alignment: .centerX, spacing: 4)
        let textStack = HubTheme.makeStack([titleLabel, instructionLabel, targetLabel], orientation: .vertical, alignment: .leading, spacing: 3)
        textStack.widthAnchor.constraint(equalToConstant: 185).isActive = true
        let topStack = HubTheme.makeStack([iconStack, textStack], orientation: .horizontal, alignment: .centerY, spacing: 7)

        let footer = HubTheme.makeStack([settingsButton, HubTheme.makeSpacer(priority: .init(1)), closeButton], orientation: .horizontal, alignment: .centerY, spacing: 8)
        let main = HubTheme.makeStack([topStack, footer], orientation: .vertical, alignment: .width, spacing: 7)
        card.addSubview(main)
        main.pinEdges(to: card, inset: 11)
        return card
    }

    private func windowFrame(ownerNames: Set<String>) -> NSRect? {
        guard let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return nil }

        var candidates: [NSRect] = []
        for info in windows {
            guard let owner = info[kCGWindowOwnerName as String] as? String,
                  ownerNames.contains(owner),
                  let layer = info[kCGWindowLayer as String] as? NSNumber,
                  layer.intValue == 0,
                  let rawBounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: rawBounds) else { continue }

            let desktopTop = NSScreen.screens.map(\.frame.maxY).max() ?? NSScreen.main?.frame.maxY ?? 900
            candidates.append(NSRect(
                x: bounds.minX,
                y: desktopTop - bounds.maxY,
                width: bounds.width,
                height: bounds.height
            ))
        }
        return candidates.max { $0.width * $0.height < $1.width * $1.height }
    }

    private func settingsWindowFrame() -> NSRect? {
        windowFrame(ownerNames: ["System Settings", "系统设置"])
    }

    private func confirmationWindowFrame() -> NSRect? {
        guard let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else { return nil }

        for info in windows {
            let owner = (info[kCGWindowOwnerName as String] as? String ?? "").lowercased()
            let name = (info[kCGWindowName as String] as? String ?? "").lowercased()
            let isSystemSettings = owner == "system settings" || owner == "系统设置"
            let isConfirmationOwner = owner.contains("universalaccessauthwarn")
                || owner.contains("securityagent")
                || owner.contains("authwarn")
            let isPermissionDialog = !isSystemSettings && (name.contains("device control and data access")
                || name.contains("screen recording")
                || name.contains("accessibility"))
            guard isConfirmationOwner || isPermissionDialog,
                  let layer = info[kCGWindowLayer as String] as? NSNumber,
                  layer.intValue == 0,
                  let rawBounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: rawBounds) else { continue }

            let desktopTop = NSScreen.screens.map(\.frame.maxY).max() ?? NSScreen.main?.frame.maxY ?? 900
            return NSRect(
                x: bounds.minX,
                y: desktopTop - bounds.maxY,
                width: bounds.width,
                height: bounds.height
            )
        }
        return nil
    }

    private func reposition() {
        let panelSize = frame.size
        let anchor = settingsWindowFrame() ?? NSApp.keyWindow?.frame
        guard let anchor else {
            if let screen = NSScreen.main?.visibleFrame {
                setFrameOrigin(NSPoint(x: screen.midX - panelSize.width / 2, y: screen.midY - panelSize.height / 2))
            }
            return
        }

        let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchor) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? anchor
        let confirmation = confirmationWindowFrame()
        let candidates = [
            NSRect(x: anchor.maxX + 12, y: anchor.maxY - panelSize.height, width: panelSize.width, height: panelSize.height),
            NSRect(x: anchor.minX - panelSize.width - 12, y: anchor.maxY - panelSize.height, width: panelSize.width, height: panelSize.height),
            NSRect(x: anchor.midX - panelSize.width / 2, y: anchor.maxY + 12, width: panelSize.width, height: panelSize.height),
            NSRect(x: anchor.midX - panelSize.width / 2, y: anchor.minY - panelSize.height - 12, width: panelSize.width, height: panelSize.height),
        ]
        let candidate = candidates.first(where: { rect in
            visible.contains(rect) && (confirmation == nil || !rect.intersects(confirmation!))
        }) ?? candidates.first(where: { visible.intersects($0) && (confirmation == nil || !$0.intersects(confirmation!)) })
        guard var frame = candidate else { return }
        frame.origin.x = min(max(frame.origin.x, visible.minX + 8), visible.maxX - panelSize.width - 8)
        frame.origin.y = min(max(frame.origin.y, visible.minY + 8), visible.maxY - panelSize.height - 8)
        setFrame(frame, display: true)
    }
}

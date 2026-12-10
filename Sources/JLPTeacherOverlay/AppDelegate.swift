import AppKit
import AVFoundation
import Combine
import SwiftUI
import OverlayCore

/// Ties everything together: settings → overlay window, camera → processor → window, menu bar, URL commands,
/// and the rules for when the camera must stop.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store = SettingsStore()
    private let status = OverlayStatus()
    private let camera = CameraController()
    private let processor = VideoProcessor()
    private var window: OverlayWindow!
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()
    private var applied: OverlaySettings?
    /// The teacher allowed the whiteboard to start the camera without asking again (until the app quits).
    private var urlStartAllowedForSession = false
    private var approvalOpen = false
    private var lastForegroundApp = NSWorkspace.shared.frontmostApplication
    private var cameraStarting = false
    private var mouthZoom = false
    private var mouthShortcutAvailable = false
    private lazy var mouthShortcut = MouthZoomShortcut { [weak self] in self?.toggleMouthZoom() }
    /// A processed frame is waiting for the main thread (touched from the video queue: guarded by its lock, never
    /// by DispatchQueue.main.sync, which could deadlock with stopping the session from the main thread).
    private let pendingLock = NSLock()
    private var displayPending = false
    private var shownBuffers: [CVPixelBuffer] = []   // keeps the last surfaces alive while the layer shows them
    private var lastError: String?
    private var firstFrameShown = false

    // MARK: Launch and quit

    func applicationDidFinishLaunching(_ note: Notification) {
        Log.info("launch \(Bundle.main.bundleIdentifier ?? "") \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "")")
        window = OverlayWindow()
        window.onUserMovedOrResized = { [weak self] frame in self?.userMovedOverlay(to: frame) }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "person.crop.square", accessibilityDescription: "JLP Teacher Overlay")
        statusItem.autosaveName = "JLPTeacherOverlay"
        statusItem.isVisible = true
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        camera.onFrame = { [weak self] pixels, _ in self?.handle(pixels) }
        camera.onStoppedUnexpectedly = { [weak self] message in self?.stopCamera(reason: message, isError: true) }

        store.$settings.receive(on: RunLoop.main).sink { [weak self] in self?.apply($0) }.store(in: &cancellables)
        observeSystem()
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.reportStats() }

        // First launch: open the settings so the teacher sees where the controls are.
        if !UserDefaults.standard.bool(forKey: "launchedBefore") {
            UserDefaults.standard.set(true, forKey: "launchedBefore")
            showSettings()
        }
    }

    func applicationWillTerminate(_ note: Notification) {
        camera.stopAndWait()
        Log.info("quit: camera stopped")
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings(); return true
    }

    // MARK: Settings → window and camera

    private func apply(_ s: OverlaySettings) {
        let old = applied
        applied = s
        window.apply(shape: s.shape, clickThrough: s.clickThrough, opacity: s.opacity, backdrop: s.backdrop && s.effectiveRemoveBackground)
        placeWindow(s)
        var cfg = processor.config
        cfg.removeBackground = s.effectiveRemoveBackground
        cfg.mirror = s.mirror
        cfg.mouthZoom = s.visible && mouthZoom
        cfg.quality = s.quality
        cfg.edgeSoftness = s.edgeSoftness
        cfg.aspect = s.shape.aspect
        let scale = window.screen?.backingScaleFactor ?? 2
        cfg.outputWidth = min(1080, Int(CGFloat(s.width) * scale))
        processor.config = cfg

        if s.visible && old?.visible != true { startCamera() }
        if !s.visible && old?.visible == true { stopCamera(reason: nil, isError: false) }
    }

    /// The chosen display; else the one the overlay is on; else the one with the menu bar. (Not NSScreen.main: that
    /// follows the keyboard focus, so the overlay would jump to another monitor when a URL command arrives.)
    private func screen(for s: OverlaySettings) -> NSScreen? {
        if let id = s.displayID, let match = NSScreen.screens.first(where: { $0.displayID == id }) { return match }
        if window.isVisible, let current = window.screen { return current }
        return NSScreen.screens.first
    }

    private func placeWindow(_ s: OverlaySettings) {
        guard let screen = screen(for: s) else { return }
        let margin = CGFloat(s.cornerMargin)
        let targetBounds = OverlayGeometry.targetBounds(screenFrame: screen.frame, visibleFrame: screen.visibleFrame, margin: margin)
        let frame = OverlayGeometry.frame(size: s.size, placement: s.placement, in: targetBounds, margin: margin)
        if window.frame != frame {
            window.setFrame(frame, display: true)
            Log.info("place \(s.placement) margin=\(Int(margin)) on \(screen.localizedName) bounds=\(targetBounds) -> \(frame) actual=\(window.frame)")
        }
    }

    private func userMovedOverlay(to frame: NSRect) {
        let center = NSPoint(x: frame.midX, y: frame.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? window.screen else { return }
        var s = store.settings
        s.displayID = screen.displayID
        s.width = Double(frame.width)
        // If dragged flush near the physical bottom/left/right edge, adopt flush 0pt margin automatically.
        let nearPhysicalBottomOrSide =
            (frame.minY - screen.frame.minY <= 16) &&
            (screen.frame.maxX - frame.maxX <= 16 || frame.minX - screen.frame.minX <= 16)
        if nearPhysicalBottomOrSide {
            s.cornerMargin = 0
        }
        let bounds = OverlayGeometry.targetBounds(
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame,
            margin: CGFloat(s.cornerMargin)
        )
        s.placement = OverlayGeometry.placement(for: frame, in: bounds, snap: s.cornerMargin <= 0.5 ? 72 : 40)
        store.settings = s
        placeWindow(store.settings)   // snap
    }

    // MARK: Camera

    private func startCamera() {
        guard !cameraStarting else { return }
        cameraStarting = true
        mouthShortcutAvailable = mouthShortcut.register()
        if !mouthShortcutAvailable { Log.info("mouth zoom shortcut Ctrl+Shift+M is unavailable") }
        lastError = nil
        firstFrameShown = false
        window.overlayView.imageLayer.contents = nil
        window.overlayView.show(message: "カメラを起動しています…")
        window.orderFrontRegardless()
        setStatus("起動中…", error: false)
        Task { @MainActor in
            defer { cameraStarting = false }
            do {
                try await camera.start()
                guard store.settings.visible else { camera.stop(); return }   // hidden while starting
                Log.info("camera started: \(camera.deviceName)")
                setStatus("表示中（\(camera.deviceName)）", error: false)
            } catch {
                Log.info("camera error: \(error.localizedDescription)")
                stopCamera(reason: error.localizedDescription, isError: true)
                showCameraError(error)
            }
        }
    }

    /// Stops the camera and hides the overlay. `reason` is shown in the menu (screen lock, sleep, errors).
    private func stopCamera(reason: String?, isError: Bool) {
        camera.stop()
        mouthShortcut.unregister()
        mouthShortcutAvailable = false
        mouthZoom = false
        processor.config.mouthZoom = false
        window.orderOut(nil)
        window.overlayView.imageLayer.contents = nil
        shownBuffers.removeAll()
        if store.settings.visible {
            applied?.visible = false          // already stopped here: apply() must not stop (and log) again
            store.settings.visible = false
        }
        setStatus(reason.map { "停止中：\($0)" } ?? "停止中", error: isError)
        if let reason { Log.info("camera stopped: \(reason)") } else { Log.info("camera stopped") }
    }

    private func handle(_ pixels: CVPixelBuffer) {
        // Called on the video queue. Skip the frame if the screen has not taken the previous one yet.
        pendingLock.lock()
        let busy = displayPending
        if !busy { displayPending = true }
        pendingLock.unlock()
        if busy { processor.noteDropped(); return }
        let output = processor.process(pixels)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingLock.lock(); self.displayPending = false; self.pendingLock.unlock()
            guard self.store.settings.visible, self.camera.isRunning else { return }
            switch output {
            case .image(let surface, let buffer):
                self.shownBuffers.append(buffer)
                if self.shownBuffers.count > 3 { self.shownBuffers.removeFirst() }
                CATransaction.begin(); CATransaction.setDisableActions(true)
                self.window.overlayView.imageLayer.contents = surface
                CATransaction.commit()
                if !self.firstFrameShown || self.lastError != nil {
                    self.firstFrameShown = true
                    self.lastError = nil
                    self.window.overlayView.show(message: nil)
                    self.setStatus("表示中（\(self.camera.deviceName)）", error: false)
                }
            case .failed(let message):
                // Fail closed: never fall back to the unmasked camera image.
                self.window.overlayView.imageLayer.contents = nil
                self.window.overlayView.show(message: "背景除去ができないため映像を隠しています")
                if self.lastError != message { Log.info("segmentation failed: \(message)") }
                self.lastError = message
                self.setStatus(message, error: true)
            }
        }
    }

    private func reportStats() {
        let st = processor.takeStats()
        guard camera.isRunning, st.frames + st.failures > 0 else { return }
        let fps = Double(st.frames) / 2
        let avg = st.frames > 0 ? st.totalMs / Double(st.frames) : 0
        let seg = st.frames > 0 ? st.segmentMs / Double(st.frames) : 0
        Log.info(String(format: "stats fps=%.1f avg=%.1fms seg=%.1fms max=%.1fms dropped=%d failures=%d quality=%@ width=%d",
                        fps, avg, seg, st.maxMs, st.dropped, st.failures, processor.config.quality.rawValue, processor.config.outputWidth))
        if lastError == nil {
            setStatus(String(format: "表示中 · %.0f fps · 処理 %.0f ms", fps, avg), error: false)
        }
    }

    private func setStatus(_ text: String, error: Bool) {
        status.summary = text
        status.isError = error
        statusItem.button?.image = NSImage(systemSymbolName: error ? "exclamationmark.triangle" : (camera.isRunning || cameraStarting ? "person.crop.square.fill" : "person.crop.square"),
                                           accessibilityDescription: "JLP Teacher Overlay")
    }

    private func showCameraError(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "カメラを開始できませんでした"
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        if case CameraController.CameraError.denied = error { alert.addButton(withTitle: "システム設定を開く") }
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertSecondButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: When the camera must stop

    private func observeSystem() {
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  app.activationPolicy == .regular else { return }
            self?.lastForegroundApp = app
        }
        ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.camera.stopAndWait(); self?.stopCamera(reason: "Macがスリープしたため", isError: false)
        }
        ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.stopIfRunning("画面がスリープしたため")
        }
        ws.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.stopIfRunning("ユーザが切り替わったため")
        }
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            self?.stopIfRunning("画面がロックされたため")
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.placeWindow(self.store.settings)
        }
    }

    private func stopIfRunning(_ reason: String) {
        if store.settings.visible || camera.isRunning { stopCamera(reason: reason, isError: false) }
    }

    // MARK: URL commands from the whiteboard

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { run(url) }
    }

    private func run(_ url: URL) {
        switch CommandParser.parse(url) {
        case .failure(let error):
            Log.info("url rejected: \(error)")
        case .success(let command):
            Log.info("url command: \(command)")
            // Launch Services or the confirmation dialog can activate this app. Return keyboard
            // focus after a camera command so the planner can receive the next shortcut.
            let returnTo: NSRunningApplication?
            switch command {
            case .show, .hide, .toggle, .layout:
                let frontmost = NSWorkspace.shared.frontmostApplication
                returnTo = frontmost?.activationPolicy == .regular
                    && frontmost?.processIdentifier != ProcessInfo.processInfo.processIdentifier
                    ? frontmost : lastForegroundApp
            default:
                returnTo = nil
            }
            defer {
                if !approvalOpen, let returnTo {
                    DispatchQueue.main.async { [weak self] in self?.restoreFocus(afterCameraCommandTo: returnTo) }
                }
            }
            if command.mayStartCamera(currentlyVisible: store.settings.visible) {
                guard approveCameraStartFromURL() else { Log.info("url start declined by the teacher"); return }
            }
            perform(command)
        }
    }

    private func restoreFocus(afterCameraCommandTo app: NSRunningApplication) {
        guard !approvalOpen, NSApp.isActive, !app.isTerminated,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        if #available(macOS 14, *) {
            NSApp.yieldActivation(to: app)
            app.activate(from: .current, options: [])
        } else {
            app.activate(options: [.activateIgnoringOtherApps])
        }
    }

    /// The camera never starts from a web page without the teacher saying yes on this Mac.
    private func approveCameraStartFromURL() -> Bool {
        if urlStartAllowedForSession { return true }
        guard !approvalOpen else { return false }
        approvalOpen = true
        defer { approvalOpen = false }
        let alert = NSAlert()
        alert.messageText = "ホワイトボードから先生カメラの開始を求められました"
        alert.informativeText = "カメラを開始して、映像（背景を除いたもの）を画面の最前面に表示します。映像はこのMacの中だけで処理し、保存も送信もしません。"
        alert.addButton(withTitle: "開始する")
        alert.addButton(withTitle: "開始しない")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "このアプリを終了するまで確認しない"
        NSApp.activate(ignoringOtherApps: true)
        let ok = alert.runModal() == .alertFirstButtonReturn
        if ok && alert.suppressionButton?.state == .on { urlStartAllowedForSession = true }
        return ok
    }

    private func perform(_ command: OverlayCommand) {
        var s = store.settings
        switch command {
        case .show: s.visible = true
        case .hide: s.visible = false
        case .toggle: s.visible.toggle()
        case .settings: showSettings(); return
        case .shape(let shape): s.shape = shape
        case .size(let width): s.width = width
        case .sizeStep(let step): s.width = s.steppedWidth(step)
        case .corner(let corner): s.placement = .corner(corner)
        case .layout(let corner, let size, let margin, let shape, let visible):
            if let corner { s.placement = .corner(corner) }
            if let size { s.width = size }
            if let margin { s.cornerMargin = margin }
            if let shape { s.shape = shape }
            if let visible { s.visible = visible }
        case .mirror(let value): s.mirror = value ?? !s.mirror
        case .clickThrough(let value): s.clickThrough = value ?? !s.clickThrough
        case .quality(let quality): s.quality = quality
        }
        store.settings = s
    }

    private func toggleMouthZoom() {
        guard store.settings.visible else { return }
        mouthZoom.toggle()
        processor.config.mouthZoom = mouthZoom
    }

    // MARK: Menu bar

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let s = store.settings
        let state = NSMenuItem(title: status.summary, action: nil, keyEquivalent: "")
        state.isEnabled = false
        menu.addItem(state)
        menu.addItem(.separator())
        menu.addItem(item(s.visible ? "隠す（カメラ停止）" : "表示（カメラ開始）", key: "t") { [weak self] in self?.perform(.toggle) })
        menu.addItem(.separator())

        let zoom = item("口元を拡大" + (mouthShortcutAvailable ? "（Ctrl+Shift+M）" : ""), checked: mouthZoom) { [weak self] in
            self?.toggleMouthZoom()
        }
        zoom.isEnabled = s.visible
        menu.addItem(zoom)
        menu.addItem(.separator())

        let shapes = NSMenu()
        for shape in OverlayShape.allCases {
            shapes.addItem(item(shape.label, checked: s.shape == shape) { [weak self] in self?.perform(.shape(shape)) })
        }
        menu.addItem(submenu("形", shapes))

        let sizes = NSMenu()
        sizes.addItem(item("大きく", key: "=") { [weak self] in self?.perform(.sizeStep(1)) })
        sizes.addItem(item("小さく", key: "-") { [weak self] in self?.perform(.sizeStep(-1)) })
        sizes.addItem(.separator())
        for (label, width) in [("小", 200.0), ("中", 280.0), ("大", 420.0), ("特大", 640.0)] {
            sizes.addItem(item("\(label)（\(Int(width)) pt）", checked: abs(s.width - width) < 1) { [weak self] in self?.perform(.size(width)) })
        }
        menu.addItem(submenu("大きさ（\(Int(s.width)) pt）", sizes))

        let positions = NSMenu()
        for corner in Corner.allCases {
            positions.addItem(item(corner.label, checked: s.placement == .corner(corner)) { [weak self] in self?.perform(.corner(corner)) })
        }
        if NSScreen.screens.count > 1 {
            positions.addItem(.separator())
            for screen in NSScreen.screens {
                let current = (s.displayID ?? NSScreen.screens.first?.displayID) == screen.displayID
                positions.addItem(item("ディスプレイ：\(screen.localizedName)", checked: current) { [weak self] in
                    self?.store.settings.displayID = screen.displayID
                })
            }
        }
        menu.addItem(submenu("位置", positions))

        menu.addItem(item("左右反転", checked: s.mirror) { [weak self] in self?.perform(.mirror(nil)) })
        menu.addItem(item("クリック透過（オフで移動・大きさ変更）", checked: s.clickThrough) { [weak self] in self?.perform(.clickThrough(nil)) })
        if s.shape != .person {
            menu.addItem(item("背景を消す", checked: s.removeBackground) { [weak self] in self?.store.settings.removeBackground.toggle() })
            menu.addItem(item("形の中を背景色で塗る", checked: s.backdrop) { [weak self] in self?.store.settings.backdrop.toggle() })
        }
        menu.addItem(.separator())
        menu.addItem(item("設定…", key: ",") { [weak self] in self?.showSettings() })
        menu.addItem(item("JLP Teacher Overlay を終了", key: "q") { NSApp.terminate(nil) })
    }

    private func item(_ title: String, key: String = "", checked: Bool = false, _ action: @escaping () -> Void) -> NSMenuItem {
        let item = ClosureMenuItem(title: title, keyEquivalent: key, action: action)
        item.state = checked ? .on : .off
        return item
    }

    private func submenu(_ title: String, _ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    // MARK: Settings window

    private func showSettings() {
        if settingsWindow == nil {
            let view = SettingsView(store: store, status: status) { [weak self] in self?.perform(.toggle) }
            let host = NSHostingController(rootView: view)
            let w = NSWindow(contentViewController: host)
            w.title = "JLP Teacher Overlay の設定"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

/// A menu item that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(title: String, keyEquivalent: String, action: @escaping () -> Void) {
        handler = action
        super.init(title: title, action: #selector(run), keyEquivalent: keyEquivalent)
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func run() { handler() }
}

extension NSScreen {
    var displayID: UInt32 { (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0 }
}

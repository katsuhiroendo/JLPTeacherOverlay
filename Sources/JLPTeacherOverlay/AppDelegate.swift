import AppKit
import CoreImage
import CoreVideo

/// Phase 1: show the built-in camera in an always-on-top window.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let camera = CameraController()
    private var window: OverlayWindow!
    private var statusItem: NSStatusItem!
    private var frames = 0

    func applicationDidFinishLaunching(_ note: Notification) {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let size = NSSize(width: 320, height: 240)
        window = OverlayWindow(frame: NSRect(x: screen.maxX - size.width - 24, y: screen.minY + 24, width: size.width, height: size.height))
        window.orderFrontRegardless()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "person.crop.square", accessibilityDescription: "JLP Teacher Overlay")
        let menu = NSMenu()
        menu.addItem(withTitle: "終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu

        camera.onFrame = { [weak self] pixels, _ in
            guard let self else { return }
            // Phase 1: hand the camera's own IOSurface to the layer (no copy).
            let surface = CVPixelBufferGetIOSurface(pixels)?.takeUnretainedValue()
            DispatchQueue.main.async {
                self.window.imageLayer.contents = surface
                self.frames += 1
            }
        }
        camera.onStoppedUnexpectedly = { msg in Log.info("camera stopped: \(msg)") }
        Task {
            do { try await camera.start(); Log.info("camera started: \(camera.deviceName)") }
            catch { Log.info("camera error: \(error.localizedDescription)") }
        }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            Log.info("fps=\(Double(self.frames) / 2)"); self.frames = 0
        }
    }

    func applicationWillTerminate(_ note: Notification) { camera.stopAndWait() }
}

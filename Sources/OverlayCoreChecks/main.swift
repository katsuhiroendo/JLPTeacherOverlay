// Logic checks for OverlayCore. Run: swift run OverlayCoreChecks  (exit code 1 on any failure)
import Foundation
import CoreGraphics
import OverlayCore

var failures = 0, passed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { passed += 1 } else { failures += 1; print("FAIL (line \(line)): \(what)") }
}
func parse(_ s: String) -> Result<OverlayCommand, CommandError> { CommandParser.parse(URL(string: s)!) }

// URL commands
check(parse("jlp-teacher-overlay://show") == .success(.show), "show")
check(parse("jlp-teacher-overlay://start") == .success(.show), "start = show")
check(parse("jlp-teacher-overlay:hide") == .success(.hide), "opaque form")
check(parse("JLP-Teacher-Overlay://STOP") == .success(.hide), "case-insensitive")
check(parse("jlp-teacher-overlay://toggle") == .success(.toggle), "toggle")
check(parse("jlp-teacher-overlay://shape?value=circle") == .success(.shape(.circle)), "shape circle")
check(parse("jlp-teacher-overlay://shape?value=rounded") == .success(.shape(.rounded)), "shape rounded")
check(parse("jlp-teacher-overlay://shape?value=star") == .failure(.badValue("star")), "bad shape")
check(parse("jlp-teacher-overlay://size?value=400") == .success(.size(400)), "size")
check(parse("jlp-teacher-overlay://size?value=99999") == .success(.size(900)), "size clamped high")
check(parse("jlp-teacher-overlay://size?value=nan") == .failure(.badValue("nan")), "size NaN rejected")
check(parse("jlp-teacher-overlay://size?step=up") == .success(.sizeStep(1)), "size up")
check(parse("jlp-teacher-overlay://position?corner=top-left") == .success(.corner(.topLeft)), "corner")
check(parse("jlp-teacher-overlay://position?corner=bottom-right&margin=0") == .success(.layout(corner: .bottomRight, size: nil, margin: 0, shape: nil, visible: nil)), "corner with margin 0")
check(parse("jlp-teacher-overlay://layout?corner=bottom-right&size=380&margin=0&show=on") == .success(.layout(corner: .bottomRight, size: 380, margin: 0, shape: nil, visible: true)), "layout full")
check(parse("jlp-teacher-overlay://layout") == .failure(.badValue("empty layout")), "empty layout rejected")
check(parse("jlp-teacher-overlay://position?corner=middle") == .failure(.badValue("middle")), "bad corner")
check(parse("jlp-teacher-overlay://mirror?value=off") == .success(.mirror(false)), "mirror off")
check(parse("jlp-teacher-overlay://mirror") == .success(.mirror(nil)), "mirror toggle")
check(parse("jlp-teacher-overlay://clickthrough?value=on") == .success(.clickThrough(true)), "clickthrough")
check(parse("jlp-teacher-overlay://quality?value=fast") == .success(.quality(.fast)), "quality")
check(parse("jlp-teacher-overlay://quality?value=max") == .failure(.badValue("max")), "bad quality")
check(parse("jlp-teacher-overlay://record") == .failure(.unknownCommand("record")), "unknown command")
check(parse("https://show") == .failure(.wrongScheme), "other scheme")
check(parse("jlp-teacher-overlay://show?" + String(repeating: "a", count: 300)) == .failure(.tooLong), "too long")
// Camera-start approval
check(OverlayCommand.show.mayStartCamera(currentlyVisible: false), "show from hidden asks")
check(!OverlayCommand.show.mayStartCamera(currentlyVisible: true), "show when visible does not ask")
check(OverlayCommand.toggle.mayStartCamera(currentlyVisible: false), "toggle from hidden asks")
check(!OverlayCommand.hide.mayStartCamera(currentlyVisible: false), "hide never asks")
check(!OverlayCommand.shape(.circle).mayStartCamera(currentlyVisible: false), "shape never asks")
check(OverlayCommand.layout(corner: .bottomRight, size: 380, margin: 0, shape: nil, visible: true).mayStartCamera(currentlyVisible: false), "layout show=on from hidden asks")
check(!OverlayCommand.layout(corner: .bottomRight, size: 380, margin: 0, shape: nil, visible: true).mayStartCamera(currentlyVisible: true), "layout show=on when visible does not ask")
check(!OverlayCommand.layout(corner: .bottomRight, size: 380, margin: 0, shape: nil, visible: nil).mayStartCamera(currentlyVisible: false), "layout without show never asks")

// Settings
var s = OverlaySettings()
check(s.shape == .person && s.effectiveRemoveBackground, "default person with removal")
s.shape = .person; s.removeBackground = false
check(s.effectiveRemoveBackground, "person always removes background")
s.shape = .circle
check(!s.effectiveRemoveBackground, "circle may keep background when asked")
s.width = 5000; check(s.clamped().width == OverlaySettings.maxWidth, "width clamp high")
s.width = -3; check(s.clamped().width == OverlaySettings.minWidth, "width clamp low")
s.width = .nan; check(s.clamped().width == 280, "width NaN")
s = OverlaySettings(); s.width = 300
check(s.size == CGSize(width: 300, height: 400), "person size 3:4")
s.shape = .circle; check(s.size == CGSize(width: 300, height: 300), "circle square size")
s.width = 280; check(s.steppedWidth(1) == 340 && s.steppedWidth(-1) == 220, "size steps")
s.width = 900; check(s.steppedWidth(1) == 900, "size step max")
s.width = 160; check(s.steppedWidth(-1) == 120, "size step min")

// Persistence: round trip, never visible at launch, garbage ignored
let suite = "overlay.checks.\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!
var saved = OverlaySettings(); saved.shape = .rounded; saved.width = 420; saved.mirror = false; saved.visible = true
saved.placement = .free(x: 0.25, y: 0.75); saved.displayID = 7
saved.save(to: defaults)
let loaded = OverlaySettings.load(from: defaults)
check(loaded.shape == .rounded && loaded.width == 420 && !loaded.mirror && loaded.placement == .free(x: 0.25, y: 0.75) && loaded.displayID == 7, "round trip")
check(!loaded.visible, "camera never auto-starts at launch")
defaults.set(Data("not json".utf8), forKey: OverlaySettings.defaultsKey)
check(OverlaySettings.load(from: defaults) == OverlaySettings(), "corrupt settings fall back to defaults")
defaults.removePersistentDomain(forName: suite)

let old = Data(#"{"shape":"circle","width":500}"#.utf8)   // saved by an older version: missing keys
defaults.set(old, forKey: OverlaySettings.defaultsKey)
let migrated = OverlaySettings.load(from: defaults)
check(migrated.shape == .circle && migrated.width == 500 && migrated.mirror && migrated.backdrop, "older settings keep their values")
defaults.removePersistentDomain(forName: suite)

// Geometry
let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
let size = CGSize(width: 200, height: 100)
check(OverlayGeometry.frame(size: size, placement: .corner(.bottomRight), in: screen) == CGRect(x: 776, y: 24, width: 200, height: 100), "bottom right")
check(OverlayGeometry.frame(size: size, placement: .corner(.bottomRight), in: screen, margin: 0) == CGRect(x: 800, y: 0, width: 200, height: 100), "bottom right flush margin 0")
let fullRetina = CGRect(x: 0, y: 0, width: 1728, height: 1117)
let dockVisible = CGRect(x: 0, y: 60, width: 1728, height: 1024)
let flushBounds = OverlayGeometry.targetBounds(screenFrame: fullRetina, visibleFrame: dockVisible, margin: 0)
check(flushBounds == CGRect(x: 0, y: 0, width: 1728, height: 1084), "flush margin 0 ignores 60pt Dock minY while keeping menu bar maxY")
check(OverlayGeometry.frame(size: CGSize(width: 428, height: 428), placement: .corner(.bottomRight), in: flushBounds, margin: 0) == CGRect(x: 1300, y: 0, width: 428, height: 428), "flush bottomRight sits at y=0 even with visible Dock")
check(OverlayGeometry.targetBounds(screenFrame: fullRetina, visibleFrame: dockVisible, margin: 24) == dockVisible, "non-zero margin keeps visibleFrame above Dock")
check(OverlayGeometry.frame(size: size, placement: .corner(.topLeft), in: screen) == CGRect(x: 24, y: 676, width: 200, height: 100), "top left")
check(OverlayGeometry.frame(size: size, placement: .free(x: 0.5, y: 0.5), in: screen) == CGRect(x: 400, y: 350, width: 200, height: 100), "centre")
check(OverlayGeometry.frame(size: size, placement: .free(x: 1, y: 1), in: screen).maxX <= 1000, "free stays on screen")
let offset = CGRect(x: -1920, y: 100, width: 1920, height: 1080)   // a display left of the main one
check(OverlayGeometry.frame(size: size, placement: .corner(.topLeft), in: offset) == CGRect(x: -1896, y: 1056, width: 200, height: 100), "other display")
let huge = OverlayGeometry.frame(size: CGSize(width: 5000, height: 5000), placement: .corner(.topLeft), in: screen)
check(huge.width <= screen.width && huge.height <= screen.height && huge.width == huge.height, "never larger than screen, keeps aspect")
let tall = OverlayGeometry.frame(size: CGSize(width: 640, height: 853), placement: .corner(.topLeft), in: CGRect(x: 0, y: 60, width: 1312, height: 762))
check(tall.height == 714 && abs(tall.width / tall.height - 640.0 / 853.0) < 0.01, "tall person shape shrinks to fit, keeping 3:4")
check(OverlayGeometry.placement(for: CGRect(x: 790, y: 10, width: 200, height: 100), in: screen) == .corner(.bottomRight), "snap corner")
if case .free(let x, let y) = OverlayGeometry.placement(for: CGRect(x: 400, y: 350, width: 200, height: 100), in: screen) {
    check(abs(x - 0.5) < 1e-9 && abs(y - 0.5) < 1e-9, "free from frame")
} else { check(false, "free from frame") }
// Free placement round trip
let p = OverlayGeometry.placement(for: CGRect(x: 300, y: 200, width: 200, height: 100), in: screen)
check(OverlayGeometry.frame(size: size, placement: p, in: screen) == CGRect(x: 300, y: 200, width: 200, height: 100), "free round trip")

// Pronunciation close-up: center the lips, preserve aspect, and clamp near frame edges.
let cameraFrame = CGRect(x: 0, y: 0, width: 1280, height: 720)
let lips = CGRect(x: 585, y: 280, width: 110, height: 22)
let closeUp = MouthCrop.frame(lips: lips, faceWidth: 320, in: cameraFrame, aspect: 0.75)
check(closeUp?.midX == lips.midX && closeUp?.midY == lips.midY, "close-up centers the lips")
check(closeUp.map { abs($0.width / $0.height - 0.75) < 0.001 } ?? false, "close-up preserves overlay aspect")
let openLips = lips.insetBy(dx: 0, dy: -12)
check(MouthCrop.frame(lips: openLips, faceWidth: 320, in: cameraFrame, aspect: 0.75) == closeUp, "opening lips does not change magnification")
let edge = MouthCrop.frame(lips: lips.offsetBy(dx: -575, dy: -270), faceWidth: 320, in: cameraFrame, aspect: 1)
check(edge.map { cameraFrame.contains($0) && $0.minX == 0 && $0.minY == 0 } ?? false, "close-up clamps to frame")
check(MouthCrop.frame(lips: .zero, faceWidth: 320, in: cameraFrame, aspect: 1) == nil, "invalid lips fall back")

print("OverlayCoreChecks: \(passed) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)

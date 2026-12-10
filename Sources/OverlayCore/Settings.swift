import Foundation
import CoreGraphics

/// The overlay's shape. `person` shows only the cut-out person; the others frame the (background-removed) image.
public enum OverlayShape: String, Codable, CaseIterable, Sendable {
    case person, circle, square, rounded

    public var label: String {
        switch self {
        case .person: return "人物のみ"
        case .circle: return "円"
        case .square: return "四角"
        case .rounded: return "角丸四角"
        }
    }
    /// Width ÷ height of the window.
    public var aspect: CGFloat { self == .person ? 3.0 / 4.0 : 1 }
    /// Corner radius as a fraction of the width.
    public var cornerFraction: CGFloat {
        switch self {
        case .person, .square: return 0
        case .circle: return 0.5
        case .rounded: return 0.18
        }
    }
}

public enum Corner: String, Codable, CaseIterable, Sendable {
    case topLeft = "top-left", topRight = "top-right", bottomLeft = "bottom-left", bottomRight = "bottom-right"
    public var label: String {
        switch self {
        case .topLeft: return "左上"
        case .topRight: return "右上"
        case .bottomLeft: return "左下"
        case .bottomRight: return "右下"
        }
    }
}

public enum SegmentationQuality: String, Codable, CaseIterable, Sendable {
    case fast, balanced, accurate
    public var label: String {
        switch self {
        case .fast: return "速さ優先（負荷が最も低い）"
        case .balanced: return "標準"
        case .accurate: return "精度優先（負荷が高い）"
        }
    }
}

/// Where the overlay sits: snapped to a corner, or anywhere (the window's centre as a fraction of the screen's
/// usable area, so it survives resolution changes).
public enum Placement: Codable, Equatable, Sendable {
    case corner(Corner)
    case free(x: Double, y: Double)
}

/// Everything the teacher can set. Saved as JSON in UserDefaults and restored at launch.
public struct OverlaySettings: Codable, Equatable, Sendable {
    public static let minWidth: Double = 120
    public static let maxWidth: Double = 900
    public static let sizeSteps: [Double] = [160, 220, 280, 340, 420, 520, 640, 780, 900]
    public static let margin: CGFloat = 24
    public static let minMargin: Double = 0
    public static let maxMargin: Double = 64

    public var shape: OverlayShape = .person
    public var width: Double = 280
    public var cornerMargin: Double = Double(Self.margin)
    public var placement: Placement = .corner(.bottomRight)
    /// The display the overlay sits on (CGDirectDisplayID); nil = the main display.
    public var displayID: UInt32? = nil
    public var mirror: Bool = true
    public var clickThrough: Bool = true
    /// Only the framed shapes may show the room behind the teacher, and only when the teacher turns this off.
    public var removeBackground: Bool = true
    public var quality: SegmentationQuality = .balanced
    /// Softens the cut-out's edge (0 = hard, 1 = soft).
    public var edgeSoftness: Double = 0.4
    public var opacity: Double = 1
    /// Framed shapes (circle, square, rounded) are filled with a plain colour behind the cut-out person, so the
    /// shape stays visible without showing the room.
    public var backdrop: Bool = true
    /// Whether the overlay should be on screen (the camera runs only while it is).
    public var visible: Bool = false

    public init() {}

    // Decode field by field so settings saved by an older version (missing keys) keep their other values.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = OverlaySettings()
        shape = (try? c.decode(OverlayShape.self, forKey: .shape)) ?? d.shape
        width = (try? c.decode(Double.self, forKey: .width)) ?? d.width
        cornerMargin = (try? c.decode(Double.self, forKey: .cornerMargin)) ?? d.cornerMargin
        placement = (try? c.decode(Placement.self, forKey: .placement)) ?? d.placement
        displayID = (try? c.decodeIfPresent(UInt32.self, forKey: .displayID)) ?? d.displayID
        mirror = (try? c.decode(Bool.self, forKey: .mirror)) ?? d.mirror
        clickThrough = (try? c.decode(Bool.self, forKey: .clickThrough)) ?? d.clickThrough
        removeBackground = (try? c.decode(Bool.self, forKey: .removeBackground)) ?? d.removeBackground
        quality = (try? c.decode(SegmentationQuality.self, forKey: .quality)) ?? d.quality
        edgeSoftness = (try? c.decode(Double.self, forKey: .edgeSoftness)) ?? d.edgeSoftness
        opacity = (try? c.decode(Double.self, forKey: .opacity)) ?? d.opacity
        backdrop = (try? c.decode(Bool.self, forKey: .backdrop)) ?? d.backdrop
        visible = (try? c.decode(Bool.self, forKey: .visible)) ?? d.visible
    }

    /// Background removal is always on for `person` (there is nothing else to show).
    public var effectiveRemoveBackground: Bool { shape == .person || removeBackground }

    public func clamped() -> OverlaySettings {
        var s = self
        s.width = min(max(width.isFinite ? width : 280, Self.minWidth), Self.maxWidth)
        s.cornerMargin = min(max(cornerMargin.isFinite ? cornerMargin : Double(Self.margin), Self.minMargin), Self.maxMargin)
        s.edgeSoftness = min(max(edgeSoftness.isFinite ? edgeSoftness : 0.4, 0), 1)
        s.opacity = min(max(opacity.isFinite ? opacity : 1, 0.2), 1)
        if case .free(let x, let y) = placement {
            s.placement = .free(x: min(max(x.isFinite ? x : 0.5, 0), 1), y: min(max(y.isFinite ? y : 0.5, 0), 1))
        }
        return s
    }

    public var size: CGSize {
        let w = CGFloat(width)
        return CGSize(width: w, height: (w / shape.aspect).rounded())
    }

    /// The next size up (+1) or down (−1) from the preset steps.
    public func steppedWidth(_ direction: Int) -> Double {
        if direction > 0 { return Self.sizeSteps.first { $0 > width + 0.5 } ?? Self.maxWidth }
        return Self.sizeSteps.last { $0 < width - 0.5 } ?? Self.minWidth
    }

    // MARK: Persistence

    public static let defaultsKey = "overlaySettings.v1"

    public static func load(from defaults: UserDefaults) -> OverlaySettings {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(OverlaySettings.self, from: data) else { return OverlaySettings() }
        var s = decoded.clamped()
        s.visible = false   // never turn the camera on by itself at launch
        return s
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }
}

/// Window placement maths (AppKit coordinates: origin at the bottom left).
public enum OverlayGeometry {
    /// Target bounds for placement: when flush margin (0pt) is active, use the physical left/right/bottom screen edges
    /// even if `visibleFrame.minY` reserves space for the macOS Dock (which disappears in fullscreen Spaces, and which
    /// `.statusBar`-level overlay panels float above). Keep `visibleFrame.maxY` so top corners stay below the menu bar.
    public static func targetBounds(screenFrame: CGRect, visibleFrame: CGRect, margin: CGFloat) -> CGRect {
        guard margin <= 0.5 else { return visibleFrame }
        let minX = screenFrame.minX
        let maxX = screenFrame.maxX
        let minY = screenFrame.minY
        let maxY = max(minY + 1, visibleFrame.maxY)
        return CGRect(x: minX, y: minY, width: max(1, maxX - minX), height: maxY - minY)
    }

    public static func frame(size: CGSize, placement: Placement, in visible: CGRect, margin: CGFloat = OverlaySettings.margin) -> CGRect {
        // Larger than the screen: shrink, keeping the shape's aspect.
        let fit = min(1, (visible.width - 2 * margin) / max(size.width, 1), (visible.height - 2 * margin) / max(size.height, 1))
        let size = fit < 1 ? CGSize(width: (size.width * fit).rounded(), height: (size.height * fit).rounded()) : size
        var origin: CGPoint
        switch placement {
        case .corner(let corner):
            let left = visible.minX + margin, right = visible.maxX - margin - size.width
            let bottom = visible.minY + margin, top = visible.maxY - margin - size.height
            switch corner {
            case .topLeft: origin = CGPoint(x: left, y: top)
            case .topRight: origin = CGPoint(x: right, y: top)
            case .bottomLeft: origin = CGPoint(x: left, y: bottom)
            case .bottomRight: origin = CGPoint(x: right, y: bottom)
            }
        case .free(let x, let y):
            origin = CGPoint(x: visible.minX + CGFloat(x) * visible.width - size.width / 2,
                             y: visible.minY + CGFloat(y) * visible.height - size.height / 2)
        }
        origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
        origin.y = min(max(origin.y, visible.minY), visible.maxY - size.height)
        return CGRect(origin: origin, size: size)
    }

    /// Turns a dragged window frame into a placement: a corner when it ends near one, otherwise free.
    public static func placement(for frame: CGRect, in visible: CGRect, snap: CGFloat = 40) -> Placement {
        let nearLeft = frame.minX - visible.minX < snap, nearRight = visible.maxX - frame.maxX < snap
        let nearBottom = frame.minY - visible.minY < snap, nearTop = visible.maxY - frame.maxY < snap
        switch (nearLeft, nearRight, nearBottom, nearTop) {
        case (true, _, _, true): return .corner(.topLeft)
        case (_, true, _, true): return .corner(.topRight)
        case (true, _, true, _): return .corner(.bottomLeft)
        case (_, true, true, _): return .corner(.bottomRight)
        default:
            let x = visible.width > 0 ? Double((frame.midX - visible.minX) / visible.width) : 0.5
            let y = visible.height > 0 ? Double((frame.midY - visible.minY) / visible.height) : 0.5
            return .free(x: min(max(x, 0), 1), y: min(max(y, 0), 1))
        }
    }
}

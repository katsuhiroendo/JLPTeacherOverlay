import Foundation

/// A request from the whiteboard (or any page) through the `jlp-teacher-overlay://` URL scheme.
///
///   jlp-teacher-overlay://show            show the overlay and start the camera (asks the teacher first)
///   jlp-teacher-overlay://hide            hide the overlay and stop the camera
///   jlp-teacher-overlay://toggle          show ↔ hide (showing asks the teacher first)
///   jlp-teacher-overlay://shape?value=person|circle|square|rounded
///   jlp-teacher-overlay://size?value=120…900   or  ?step=up|down
///   jlp-teacher-overlay://position?corner=top-left|top-right|bottom-left|bottom-right[&margin=0…64]
///   jlp-teacher-overlay://layout?corner=...&size=120…900&margin=0…64&shape=...&show=on|off
///   jlp-teacher-overlay://mirror?value=on|off|toggle
///   jlp-teacher-overlay://clickthrough?value=on|off|toggle
///   jlp-teacher-overlay://quality?value=fast|balanced|accurate   background-removal quality
///   jlp-teacher-overlay://settings        open the settings window
///
/// `start` and `stop` are accepted as synonyms of `show` and `hide`.
public enum OverlayCommand: Equatable, Sendable {
    case show, hide, toggle, settings
    case shape(OverlayShape)
    case size(Double)
    case sizeStep(Int)
    case corner(Corner)
    case layout(corner: Corner?, size: Double?, margin: Double?, shape: OverlayShape?, visible: Bool?)
    case mirror(Bool?)          // nil = toggle
    case clickThrough(Bool?)    // nil = toggle
    case quality(SegmentationQuality)

    public static let scheme = "jlp-teacher-overlay"

    /// Whether running the command could turn the camera on (then the teacher must approve it).
    public func mayStartCamera(currentlyVisible: Bool) -> Bool {
        switch self {
        case .show: return !currentlyVisible
        case .toggle: return !currentlyVisible
        case .layout(_, _, _, _, let visible): return visible == true && !currentlyVisible
        default: return false
        }
    }
}

public enum CommandError: Error, Equatable, Sendable {
    case wrongScheme, unknownCommand(String), badValue(String), tooLong
}

public enum CommandParser {
    public static func parse(_ url: URL) -> Result<OverlayCommand, CommandError> {
        guard url.absoluteString.count <= 256 else { return .failure(.tooLong) }
        guard url.scheme?.lowercased() == OverlayCommand.scheme else { return .failure(.wrongScheme) }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        // jlp-teacher-overlay://show and jlp-teacher-overlay:show both work.
        var name = (url.host ?? "").lowercased()
        if name.isEmpty { name = (components?.path ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased() }
        var query: [String: String] = [:]
        for item in components?.queryItems ?? [] { query[item.name.lowercased()] = item.value?.lowercased() ?? "" }

        func toggleValue() -> Result<Bool?, CommandError> {
            switch query["value"] ?? "toggle" {
            case "on", "true", "1": return .success(true)
            case "off", "false", "0": return .success(false)
            case "toggle", "": return .success(nil)
            case let v: return .failure(.badValue(v))
            }
        }

        switch name {
        case "show", "start": return .success(.show)
        case "hide", "stop": return .success(.hide)
        case "toggle": return .success(.toggle)
        case "settings", "preferences": return .success(.settings)
        case "shape":
            guard let v = query["value"], let shape = OverlayShape(rawValue: v) else { return .failure(.badValue(query["value"] ?? "")) }
            return .success(.shape(shape))
        case "size":
            if let step = query["step"] {
                switch step {
                case "up", "+1", "larger": return .success(.sizeStep(1))
                case "down", "-1", "smaller": return .success(.sizeStep(-1))
                default: return .failure(.badValue(step))
                }
            }
            guard let v = query["value"], let width = Double(v), width.isFinite else { return .failure(.badValue(query["value"] ?? "")) }
            return .success(.size(min(max(width, OverlaySettings.minWidth), OverlaySettings.maxWidth)))
        case "position":
            guard let v = query["corner"], let corner = Corner(rawValue: v) else { return .failure(.badValue(query["corner"] ?? "")) }
            if let mStr = query["margin"] {
                guard let m = Double(mStr), m.isFinite else { return .failure(.badValue(mStr)) }
                let clamped = min(max(m, OverlaySettings.minMargin), OverlaySettings.maxMargin)
                return .success(.layout(corner: corner, size: nil, margin: clamped, shape: nil, visible: nil))
            }
            return .success(.corner(corner))
        case "layout":
            var corner: Corner? = nil
            if let v = query["corner"] {
                guard let c = Corner(rawValue: v) else { return .failure(.badValue(v)) }
                corner = c
            }
            var sizeVal: Double? = nil
            if let v = query["size"] {
                guard let w = Double(v), w.isFinite else { return .failure(.badValue(v)) }
                sizeVal = min(max(w, OverlaySettings.minWidth), OverlaySettings.maxWidth)
            }
            var marginVal: Double? = nil
            if let v = query["margin"] {
                guard let m = Double(v), m.isFinite else { return .failure(.badValue(v)) }
                marginVal = min(max(m, OverlaySettings.minMargin), OverlaySettings.maxMargin)
            }
            var shapeVal: OverlayShape? = nil
            if let v = query["shape"] {
                guard let sh = OverlayShape(rawValue: v) else { return .failure(.badValue(v)) }
                shapeVal = sh
            }
            var visibleVal: Bool? = nil
            if let v = query["show"] {
                switch v {
                case "on", "true", "1", "yes": visibleVal = true
                case "off", "false", "0", "no": visibleVal = false
                default: return .failure(.badValue(v))
                }
            }
            if corner == nil && sizeVal == nil && marginVal == nil && shapeVal == nil && visibleVal == nil {
                return .failure(.badValue("empty layout"))
            }
            return .success(.layout(corner: corner, size: sizeVal, margin: marginVal, shape: shapeVal, visible: visibleVal))
        case "quality":
            guard let v = query["value"], let quality = SegmentationQuality(rawValue: v) else { return .failure(.badValue(query["value"] ?? "")) }
            return .success(.quality(quality))
        case "mirror": return toggleValue().map { .mirror($0) }
        case "clickthrough": return toggleValue().map { .clickThrough($0) }
        default: return .failure(.unknownCommand(name))
        }
    }
}

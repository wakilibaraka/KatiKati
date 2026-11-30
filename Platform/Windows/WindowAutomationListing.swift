import AppKit
import CoreGraphics
import Foundation

/// One-line replies for the control socket's `list windows` and `list screens`. Values are separated
/// with `;` and never contain a newline, because the protocol is a single reply line.
@MainActor
enum WindowAutomationListing {
    static func windows() -> String {
        let listed = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                kCGNullWindowID) as? [[String: Any]] ?? []
        let ownPID = getpid()
        var rows: [String] = []
        for info in listed {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID,
                  let id = info[kCGWindowNumber as String] as? Int,
                  let bounds = info[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            let app = sanitize(info[kCGWindowOwnerName as String] as? String ?? "?")
            let title = sanitize(info[kCGWindowName as String] as? String ?? "")
            let frame = "\(Int(bounds["X"] ?? 0)),\(Int(bounds["Y"] ?? 0)),\(Int(bounds["Width"] ?? 0)),\(Int(bounds["Height"] ?? 0))"
            rows.append("id=\(id) pid=\(pid) app=\(app) title=\(title) frame=\(frame)")
        }
        return "ok windows=\(rows.count) " + rows.joined(separator: " ; ")
    }

    static func screens() -> String {
        let screens = NSScreen.screens
        let rows = screens.enumerated().map { index, screen in
            let frame = screen.frame
            let visible = screen.visibleFrame
            let name = sanitize(screen.localizedName)
            let main = screen == NSScreen.main ? "yes" : "no"
            return "index=\(index) name=\(name) main=\(main) scale=\(Int(screen.backingScaleFactor)) "
                + "frame=\(rect(frame)) visible=\(rect(visible))"
        }
        return "ok screens=\(rows.count) " + rows.joined(separator: " ; ")
    }

    private static func rect(_ rect: CGRect) -> String {
        "\(Int(rect.minX)),\(Int(rect.minY)),\(Int(rect.width)),\(Int(rect.height))"
    }

    /// The reply is one line: collapse whitespace and drop the protocol's own separators from free text.
    private static func sanitize(_ text: String) -> String {
        let collapsed = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: ";", with: ",")
        return collapsed.isEmpty ? "-" : collapsed.replacingOccurrences(of: " ", with: "_")
    }
}

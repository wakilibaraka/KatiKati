// Loop — macOS window management made elegant.
// Copyright (C) 2026 Kai Azim.
// Adapted from Loop (GPL-3.0), https://github.com/MrKai77/Loop, Loop/Automation and LoopCLI.
// Re-expressed as KatiKati's own URL and control-socket token grammar.

import Foundation

/// What an automation request asks for, before it reaches any live service. Pure so URL and socket
/// parsing can be tested without a running window manager.
enum AutomationRequest: Equatable, Sendable {
    case run(ShortcutAction)
    case listWindows
    case listScreens
}

enum AutomationCommandError: Error, Equatable, Sendable {
    case unsupportedScheme
    case missingAction
    case unknownAction(String)
    case unknownCommand(String)

    var message: String {
        switch self {
        case .unsupportedScheme: return "error unsupported scheme"
        case .missingAction: return "error expected an action: run/<action>"
        case .unknownAction(let token): return "error unknown action \(token)"
        case .unknownCommand(let token): return "error unknown command \(token)"
        }
    }
}

/// `katikati://` routing and the token spelling shared with the control socket and CLI.
///
/// Accepted URL shapes, all lower-case-scheme safe:
/// - `katikati://run/snapLeftHalf`
/// - `katikati://run/snap-left-half`
/// - `katikati://run?action=snapLeftHalf`
///
/// Action names are matched case-insensitively with punctuation removed, so a shell script can write
/// `snap-left-half` while the app keeps its Swift case names.
enum AutomationCommand {
    static let scheme = "katikati"

    static func request(for url: URL) -> Result<AutomationRequest, AutomationCommandError> {
        guard url.scheme?.lowercased() == scheme else { return .failure(.unsupportedScheme) }
        let host = (url.host ?? "").lowercased()
        let path = url.pathComponents.filter { $0 != "/" }

        switch host {
        case "run":
            let token = path.first
                ?? URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name.lowercased() == "action" })?.value
            guard let token, !token.isEmpty else { return .failure(.missingAction) }
            guard let action = action(named: token) else { return .failure(.unknownAction(token)) }
            return .success(.run(action))
        case "list":
            guard let what = path.first?.lowercased() else { return .failure(.missingAction) }
            switch what {
            case "windows": return .success(.listWindows)
            case "screens": return .success(.listScreens)
            default: return .failure(.unknownCommand(what))
            }
        default:
            return .failure(.unknownCommand(host.isEmpty ? url.path : host))
        }
    }

    /// Raw-value lookup with a forgiving spelling: `snapLeftHalf`, `snap-left-half` and
    /// `SNAP_LEFT_HALF` all name the same action.
    static func action(named token: String) -> ShortcutAction? {
        let normalized = token.lowercased().filter { $0.isLetter || $0.isNumber }
        guard !normalized.isEmpty else { return nil }
        return ShortcutAction.allCases.first { $0.rawValue.lowercased() == normalized }
    }

    /// The names a person can use, one per line, for the CLI's help and the socket's error reply.
    static var actionNames: [String] { ShortcutAction.allCases.map(\.rawValue) }
}

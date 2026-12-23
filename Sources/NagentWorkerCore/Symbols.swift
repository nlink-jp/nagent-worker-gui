/// Every SF Symbol the app draws. A name that does not exist draws nothing
/// and fails nowhere, so a test turns each into an image.
public enum Symbols {
    public static func menuBar(_ state: AppState) -> String {
        switch state {
        case .normal: return "checkmark.circle"
        case .running: return "play.circle"
        case .stopped: return "pause.circle"
        case .problem: return "exclamationmark.triangle.fill"
        case .unreadable, .partlyUnreadable: return "questionmark.circle"
        }
    }

    public static let problem = "exclamationmark.triangle"
    public static let waiting = "person.crop.circle.badge.questionmark"
    public static let back = "chevron.backward"
    public static let forward = "chevron.forward"
    public static let open = "chevron.down"
    public static let closed = "chevron.right"
    public static let settings = "gearshape"
    public static let quit = "power"
    public static let copy = "doc.on.doc"
    public static let invisible = "eye.slash"

    public static let all = AppState.allCases.map(menuBar)
        + [problem, waiting, back, forward, open, closed, settings, quit, copy, invisible]
}

/// The number beside the symbol: nothing for 0, "?" when it is not known.
public func badge(_ count: Int?) -> String {
    guard let count else { return "?" }
    return count <= 0 ? "" : count > 99 ? "99+" : String(count)
}

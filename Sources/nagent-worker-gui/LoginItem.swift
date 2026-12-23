import ServiceManagement

/// Launch at login. Any state but "enabled" reads as off and can still be
/// switched on: the first registration is what an ambiguous state needs.
@MainActor
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ on: Bool) throws {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}

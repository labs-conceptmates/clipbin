import Foundation
import ServiceManagement

/// SMAppService needs no helper bundle and no deprecated LSSharedFileList dance. It throws on
/// failure — the caller shows the message rather than silently leaving the toggle wrong.
enum LaunchAtLogin {
    static var enabled: Bool { SMAppService.mainApp.status == .enabled }

    /// Returns nil on success, or a message to show next to the toggle.
    static func set(_ on: Bool) -> String? {
        do {
            on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister()
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

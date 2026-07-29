@preconcurrency import CoreServices
import ServiceManagement

@MainActor
enum LaunchAtLoginService {
    static func setEnabled(_ enabled: Bool) throws {
        if #available(macOS 13.0, *) {
            if enabled {
                if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
            } else if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            }
            return
        }

        guard let loginItems = LSSharedFileListCreate(
            nil,
            kLSSharedFileListSessionLoginItems.takeUnretainedValue(),
            nil
        )?.takeRetainedValue() else {
            throw RelayError.invalidOutput("无法访问登录项列表。")
        }
        let appURL = Bundle.main.bundleURL as CFURL
        let snapshot = LSSharedFileListCopySnapshot(loginItems, nil)?.takeRetainedValue() as? [LSSharedFileListItem] ?? []
        let existing = snapshot.first { item in
            guard let url = LSSharedFileListItemCopyResolvedURL(item, 0, nil)?.takeRetainedValue() else {
                return false
            }
            return (url as URL).standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL
        }

        if enabled, existing == nil {
            LSSharedFileListInsertItemURL(
                loginItems,
                kLSSharedFileListItemLast.takeUnretainedValue(),
                nil,
                nil,
                appURL,
                nil,
                nil
            )
        } else if !enabled, let existing {
            LSSharedFileListItemRemove(loginItems, existing)
        }
    }
}


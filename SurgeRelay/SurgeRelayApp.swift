import AppKit
import Combine
import CoreServices
import Sparkle
import SwiftUI

enum SurgeRelayWindow {
    static let main = "main"
    static let settings = "settings"
}

extension Notification.Name {
    static let showSurgeRelayAbout = Notification.Name("showSurgeRelayAbout")
}

@MainActor
enum SurgeRelaySettingsNavigation {
    private static var hasPendingAboutRequest = false

    static func requestAbout() {
        hasPendingAboutRequest = true
        NotificationCenter.default.post(name: .showSurgeRelayAbout, object: nil)
    }

    static func consumeAboutRequest() -> Bool {
        defer { hasPendingAboutRequest = false }
        return hasPendingAboutRequest
    }
}

@MainActor
enum SurgeRelayWindowController {
    static func showSettings() {
        NSApp.setActivationPolicy(.regular)
        let selector: Selector
        if #available(macOS 13.0, *) {
            selector = Selector(("showSettingsWindow:"))
        } else {
            selector = Selector(("showPreferencesWindow:"))
        }
        NSApp.sendAction(selector, to: nil, from: nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    static func showMainWindow() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        let window = NSApp.windows.first(where: {
            $0.canBecomeMain && $0.level == .normal && $0.title == "Surge Relay"
        }) ?? NSApp.windows.first(where: { $0.canBecomeMain && $0.level == .normal })
        window?.deminiaturize(nil)
        window?.makeKeyAndOrderFront(nil)
    }
}

@MainActor
private struct SurgeRelayAppInfoCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("关于 Surge Relay") {
                SurgeRelaySettingsNavigation.requestAbout()
                SurgeRelayWindowController.showSettings()
            }
        }
    }
}

@MainActor
private struct SurgeRelaySettingsCommands: Commands {
    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("设置…") {
                SurgeRelayWindowController.showSettings()
            }
            .keyboardShortcut(",", modifiers: .command)
        }
    }
}

@MainActor
final class SurgeRelayAppDelegate: NSObject, NSApplicationDelegate {
    private var launchedAsLoginItem = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        launchedAsLoginItem = Self.currentLaunchIsLoginItem
        NSApp.setActivationPolicy(launchedAsLoginItem ? .accessory : .regular)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        launchedAsLoginItem = launchedAsLoginItem || Self.currentLaunchIsLoginItem
        guard launchedAsLoginItem else {
            NSApp.setActivationPolicy(.regular)
            return
        }

        NSApp.setActivationPolicy(.accessory)
        DispatchQueue.main.async {
            NSApp.windows
                .filter { $0.level == .normal }
                .forEach { $0.orderOut(nil) }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !flag else { return true }
        sender.setActivationPolicy(.regular)
        sender.activate(ignoringOtherApps: true)
        let window = sender.windows.first(where: { $0.canBecomeMain && $0.level == .normal })
        window?.deminiaturize(nil)
        window?.makeKeyAndOrderFront(nil)
        return true
    }

    private static var currentLaunchIsLoginItem: Bool {
        NSAppleEventManager.shared()
            .currentAppleEvent?
            .paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsLogInItem)) != nil
    }
}

@MainActor
private final class SurgeRelayStatusItemController: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let updater: SPUUpdater
    private var statusItem: NSStatusItem?
    private var cancellable: AnyCancellable?

    init(model: AppModel, updater: SPUUpdater) {
        self.model = model
        self.updater = updater
        super.init()
    }

    func start() {
        guard statusItem == nil else { return }
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.statusItem = statusItem
        if let button = statusItem.button {
            button.image = SurgeRelayApp.menuBarIcon
            button.imagePosition = .imageOnly
            button.toolTip = "Surge Relay"
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        cancellable = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateIcon() }
        }
        updateIcon()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let status = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())
        menu.addItem(item("更新全部模块", action: #selector(updateAll)))
        if model.combinedRawURL(for: .ios) != nil {
            menu.addItem(item("拷贝总订阅地址", action: #selector(copyCombinedURL)))
        }
        menu.addItem(.separator())

        if model.deviceMode == .server {
            let automatic = item("自动同步", action: #selector(toggleAutomaticPublishing))
            automatic.state = model.settings.automaticallyPublish ? .on : .off
            menu.addItem(automatic)
            let login = item("登录时启动", action: #selector(toggleLaunchAtLogin))
            login.state = model.settings.launchAtLogin ? .on : .off
            menu.addItem(login)
            menu.addItem(.separator())
        }

        menu.addItem(item("打开 Surge Relay", action: #selector(showMainWindow)))
        menu.addItem(item("检查更新…", action: #selector(checkForUpdates)))
        menu.addItem(item("设置…", action: #selector(showSettings), keyEquivalent: ","))
        menu.addItem(.separator())
        menu.addItem(item("退出 Surge Relay", action: #selector(terminate)))
    }

    private func item(_ title: String, action: Selector, keyEquivalent: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        return item
    }

    private var statusTitle: String {
        if model.isWorking {
            return model.statusMessage
        }
        if model.deviceMode == .client, model.remoteConnectionState.isUnavailable {
            return "服务器无响应"
        }
        return "Surge Relay 已就绪"
    }

    private func updateIcon() {
        statusItem?.button?.alphaValue = model.deviceMode == .client
            && model.remoteConnectionState.shouldDimMenuBarIcon ? 0.35 : 1
    }

    @objc private func updateAll() {
        Task { await model.updateAll() }
    }

    @objc private func copyCombinedURL() {
        guard let url = model.combinedRawURL(for: .ios) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
    }

    @objc private func toggleAutomaticPublishing() {
        model.settings.automaticallyPublish.toggle()
        model.saveSettings()
    }

    @objc private func toggleLaunchAtLogin() {
        model.setLaunchAtLogin(!model.settings.launchAtLogin)
    }

    @objc private func showMainWindow() {
        SurgeRelayWindowController.showMainWindow()
    }

    @objc private func checkForUpdates() {
        updater.checkForUpdates()
    }

    @objc private func showSettings() {
        SurgeRelayWindowController.showSettings()
    }

    @objc private func terminate() {
        NSApp.terminate(nil)
    }
}

/// Starts AppModel runtime at process scope so menu-bar-only mode keeps serving clients.
private struct SurgeRelayRuntimeHost<Content: View>: View {
    let model: AppModel
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .task {
                await model.start()
            }
    }
}

@main
@MainActor
struct SurgeRelayApp: App {
    @NSApplicationDelegateAdaptor(SurgeRelayAppDelegate.self) private var appDelegate
    @StateObject private var model: AppModel
    private let updaterController: SPUStandardUpdaterController
    private let statusItemController: SurgeRelayStatusItemController

    init() {
        let model = AppModel()
        let updaterController = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        _model = StateObject(wrappedValue: model)
        self.updaterController = updaterController
        statusItemController = SurgeRelayStatusItemController(
            model: model,
            updater: updaterController.updater
        )
    }

    fileprivate static let menuBarIcon: NSImage = {
        let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: .bold)
        let image = NSImage(
            systemSymbolName: "dot.radiowaves.left.and.right",
            accessibilityDescription: "Surge Relay"
        )?.withSymbolConfiguration(configuration) ?? NSImage()
        image.isTemplate = true
        return image
    }()

    var body: some Scene {
        WindowGroup("Surge Relay") {
            SurgeRelayRuntimeHost(model: model) {
                RootView()
                    .environmentObject(model)
                    .environment(\.locale, Locale(identifier: "zh_CN"))
            }
            .onAppear {
                statusItemController.start()
            }
            .frame(minWidth: 920, minHeight: 640)
        }
        .windowStyle(.automatic)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            SurgeRelayAppInfoCommands()
            CommandGroup(after: .appInfo) {
                CheckForUpdatesView(updater: updaterController.updater)
            }
            SurgeRelaySettingsCommands()
            CommandGroup(after: .newItem) {
                Button("更新全部模块") {
                    Task { await model.updateAll() }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(model.isWorking || model.deviceMode == .client)
            }
        }

        Settings {
            SettingsView()
                .environmentObject(model)
                .environment(\.locale, Locale(identifier: "zh_CN"))
                .frame(minWidth: 760, minHeight: 560)
        }
    }
}

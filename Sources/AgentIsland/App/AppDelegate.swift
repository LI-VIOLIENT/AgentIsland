import AppKit

public let agentIslandActivateNotificationName = Notification.Name("local.personal.AgentIsland.activate")
public let agentIslandOpenSettingsNotificationName = Notification.Name("local.personal.AgentIsland.openSettings")

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings.shared
    private let notifications = NotificationService.shared
    private lazy var store = AgentHubStore(settings: settings)
    private var coordinator: IslandCoordinator?
    private var menuBarController: MenuBarController?
    private var settingsWindowController: SettingsWindowController?
    private var detailWindowController: DetailWindowController?
    private var activateObserver: NSObjectProtocol?
    private var openSettingsObserver: NSObjectProtocol?
    private var policyGeneration: Int = 0

    public func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        notifications.configure()

        let islandCoordinator = IslandCoordinator(
            store: store,
            settings: settings,
            notifications: notifications
        )
        self.coordinator = islandCoordinator

        let settingsWin = SettingsWindowController(
            settings: settings,
            store: store,
            onToggleIslandExpand: { [weak self] in
                guard let self else { return }
                if !self.settings.islandVisible {
                    self.settings.islandVisible = true
                }
                self.coordinator?.toggleExpanded()
            },
            onQuit: {
                NSApp.terminate(nil)
            },
            onWindowClosed: { [weak self] in
                self?.syncActivationPolicy()
            }
        )
        self.settingsWindowController = settingsWin

        let detailWin = DetailWindowController(
            store: store,
            settings: settings,
            onLocateInIsland: { [weak self] sessionId in
                self?.settings.islandVisible = true
                self?.coordinator?.expand(toSessionId: sessionId)
            },
            onWindowClosed: { [weak self] in
                self?.syncActivationPolicy()
            }
        )
        self.detailWindowController = detailWin

        islandCoordinator.onOpenSettings = { [weak self] in
            self?.openSettingsWindow()
        }
        islandCoordinator.onOpenDetailWindow = { [weak self] session in
            self?.openDetailWindow(session: session)
        }

        notifications.onSelectSession = { [weak self] sessionId in
            guard let self else { return }
            self.settings.islandVisible = true
            self.coordinator?.expand(toSessionId: sessionId)
        }

        self.menuBarController = MenuBarController(
            store: store,
            coordinator: islandCoordinator,
            settings: settings,
            onOpenSettings: { [weak self] in
                self?.openSettingsWindow()
            },
            onOpenDetailWindow: { [weak self] session in
                self?.openDetailWindow(session: session)
            }
        )

        activateObserver = DistributedNotificationCenter.default().addObserver(
            forName: agentIslandActivateNotificationName,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.openSettingsWindow()
            }
        }

        openSettingsObserver = DistributedNotificationCenter.default().addObserver(
            forName: agentIslandOpenSettingsNotificationName,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.openSettingsWindow()
            }
        }

        store.start()
        NSApp.setActivationPolicy(.accessory)

        let args = Set(CommandLine.arguments.dropFirst())
        let launchedQuietly = args.contains("--background") || wasLaunchedAsLoginItem()
        if args.contains("--open-settings") || !launchedQuietly {
            DispatchQueue.main.async { [weak self] in
                self?.openSettingsWindow()
            }
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettingsWindow()
        return true
    }

    public func applicationWillTerminate(_ notification: Notification) {
        if let activateObserver {
            DistributedNotificationCenter.default().removeObserver(activateObserver)
        }
        if let openSettingsObserver {
            DistributedNotificationCenter.default().removeObserver(openSettingsObserver)
        }
        store.stop()
        coordinator?.stop()
    }

    public func openSettingsWindow() {
        policyGeneration += 1
        promoteToRegularActivationPolicy()
        settingsWindowController?.show()
    }

    public func openDetailWindow(session: MonitoredSession) {
        policyGeneration += 1
        promoteToRegularActivationPolicy()
        detailWindowController?.show(session: session)
    }

    private func promoteToRegularActivationPolicy() {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
    }

    private func syncActivationPolicy() {
        let gen = policyGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, self.policyGeneration == gen else { return }
            let anyStandardWindowOpen = (self.settingsWindowController?.isVisible ?? false)
                || (self.detailWindowController?.isVisible ?? false)
            if !anyStandardWindowOpen && NSApp.activationPolicy() != .accessory {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }

    private func wasLaunchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else {
            return false
        }
        if event.eventID == kAEOpenApplication,
           let prop = event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue,
           prop == keyAELaunchedAsLogInItem {
            return true
        }
        return false
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        let settingsItem = NSMenuItem(title: "偏好设置…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        let hideItem = NSMenuItem(title: "隐藏 Agent Island", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(hideItem)
        appMenu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出 Agent Island", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(NSMenuItem(title: "撤销", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(NSMenuItem(title: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowMenu.addItem(NSMenuItem(title: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }

    @objc private func menuOpenSettings() {
        openSettingsWindow()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }
}

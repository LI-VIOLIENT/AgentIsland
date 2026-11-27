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

    public func applicationDidFinishLaunching(_ notification: Notification) {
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
            self?.settingsWindowController?.show()
        }
        islandCoordinator.onOpenDetailWindow = { [weak self] session in
            self?.detailWindowController?.show(session: session)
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
                self?.settingsWindowController?.show()
            },
            onOpenDetailWindow: { [weak self] session in
                self?.detailWindowController?.show(session: session)
            }
        )

        activateObserver = DistributedNotificationCenter.default().addObserver(
            forName: agentIslandActivateNotificationName,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.settings.islandVisible = true
                self.coordinator?.expand()
            }
        }

        openSettingsObserver = DistributedNotificationCenter.default().addObserver(
            forName: agentIslandOpenSettingsNotificationName,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.settingsWindowController?.show()
            }
        }

        store.start()
        NSApp.setActivationPolicy(.accessory)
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

    private func syncActivationPolicy() {
        // Keep .accessory permanently to avoid macOS 15 activation-policy switching races.
    }
}

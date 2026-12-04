import AppKit
import NoteCore
import SwiftUI

@main
struct FloatJotApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var preferencesStore: UserDefaultsPreferencesStore!
    private var contextCaptureService: ContextCaptureService!
    private var noteRepository: BookNoteRepository!
    private var clipboardAdapter: SystemClipboardAdapter!
    private var viewModel: QuickNoteViewModel!

    private var panelController: FloatingPanelController!
    private var edgeHandleController: EdgeHandleController!
    private var hotkeyManager: GlobalHotkeyManager!
    private var menuBarController: MenuBarController!
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        preferencesStore = UserDefaultsPreferencesStore()
        contextCaptureService = ContextCaptureService()
        noteRepository = BookNoteRepository()
        clipboardAdapter = SystemClipboardAdapter()

        viewModel = QuickNoteViewModel(
            contextCapturer: contextCaptureService,
            noteStore: noteRepository,
            promptAssembler: PromptAssembler(),
            clipboard: clipboardAdapter,
            preferencesStore: preferencesStore
        )

        let rootView = QuickNotePanelView(
            viewModel: viewModel,
            onOpenSettings: { [weak self] in
                self?.openSettings()
            },
            onClosePanel: { [weak self] in
                self?.panelController.hide()
            }
        )

        panelController = FloatingPanelController(
            preferencesStore: preferencesStore,
            rootView: rootView
        )
        panelController.onPanelDidShow = { [weak self] in
            self?.viewModel.setPanelVisible(true)
        }
        panelController.onPanelWillHide = { [weak self] in
            self?.viewModel.setPanelVisible(false)
            self?.viewModel.flushPendingSave()
        }

        NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: panelController.panel,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.viewModel.refreshPermissions()
            }
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.viewModel.refreshPermissions()
            }
        }

        edgeHandleController = EdgeHandleController(
            preferencesStore: preferencesStore,
            onTriggerPanel: { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    await self.viewModel.handleTogglePanel(panelController: self.panelController)
                }
            }
        )

        hotkeyManager = GlobalHotkeyManager()
        hotkeyManager.register(
            onTogglePanel: { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    await self.viewModel.handleTogglePanel(panelController: self.panelController)
                }
            },
            onQuickExcerpt: { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    await self.viewModel.handleQuickExcerpt(panelController: self.panelController)
                }
            }
        )

        menuBarController = MenuBarController(
            onTogglePanel: { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    await self.viewModel.handleTogglePanel(panelController: self.panelController)
                }
            },
            onOpenSettings: { [weak self] in
                self?.openSettings()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        viewModel?.flushPendingSave()
    }

    private func openSettings() {
        if settingsWindow == nil {
            let settingsView = SettingsView(
                preferencesStore: preferencesStore,
                contextCapturer: contextCaptureService
            )
            let hosting = NSHostingController(rootView: settingsView)
            let window = NSWindow(contentViewController: hosting)
            window.title = "浮窗小记 · 偏好设置"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

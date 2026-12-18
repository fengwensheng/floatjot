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
    private var typoraContextCapturer: TyporaContextCapturer!
    private var noteRepository: BookNoteRepository!
    private var nonReadingNoteRepository: NonReadingNoteRepository!
    private var nonReadingPromptAssembler: NonReadingPromptAssembler!
    private var foregroundContextResolver: ForegroundContextResolving!
    private var promptBoardDraftStore: FilePromptBoardDraftStore!
    private var clipboardAdapter: SystemClipboardAdapter!
    private var viewModel: QuickNoteViewModel!
    private var promptBoardViewModel: PromptBoardViewModel!

    private var panelController: FloatingPanelController!
    private var edgeHandleController: EdgeHandleController!
    private var hotkeyManager: GlobalHotkeyManager!
    private var menuBarController: MenuBarController!
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        preferencesStore = UserDefaultsPreferencesStore()
        contextCaptureService = ContextCaptureService()
        typoraContextCapturer = TyporaContextCapturer()
        noteRepository = BookNoteRepository()
        nonReadingNoteRepository = NonReadingNoteRepository()
        nonReadingPromptAssembler = NonReadingPromptAssembler()
        // 前台上下文降级判定复用 ContextCaptureService（单一实例，不新增权限探测）。
        foregroundContextResolver = contextCaptureService
        promptBoardDraftStore = FilePromptBoardDraftStore()
        clipboardAdapter = SystemClipboardAdapter()

        viewModel = QuickNoteViewModel(
            contextCapturer: contextCaptureService,
            noteStore: noteRepository,
            promptAssembler: PromptAssembler(),
            clipboard: clipboardAdapter,
            preferencesStore: preferencesStore,
            nonReadingStore: nonReadingNoteRepository,
            nonReadingAssembler: nonReadingPromptAssembler,
            foregroundContextResolver: foregroundContextResolver
        )

        promptBoardViewModel = PromptBoardViewModel(
            markdownContextProvider: typoraContextCapturer,
            draftStore: promptBoardDraftStore,
            clipboard: clipboardAdapter,
            preferencesStore: preferencesStore,
            contextCapturer: contextCaptureService
        )

        let rootView = QuickNotePanelView(
            viewModel: viewModel,
            promptBoardViewModel: promptBoardViewModel,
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
            self?.promptBoardViewModel.refreshPermissions()
        }
        panelController.onPanelWillHide = { [weak self] in
            self?.viewModel.setPanelVisible(false)
            self?.viewModel.flushPendingSave()
            self?.promptBoardViewModel.flushPendingSave()
        }
        promptBoardViewModel.onRestorePanelFocus = { [weak self] in
            self?.panelController.showAndFocus()
        }

        NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification,
            object: panelController.panel,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.viewModel.refreshPermissions()
                self?.promptBoardViewModel.refreshPermissions()
            }
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.viewModel.refreshPermissions()
                self?.promptBoardViewModel.refreshPermissions()
                self?.promptBoardViewModel.flushPendingSave()
            }
        }

        edgeHandleController = EdgeHandleController(
            preferencesStore: preferencesStore,
            onTriggerPanel: { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    await self.handleTogglePanelForActiveTab()
                }
            }
        )

        hotkeyManager = GlobalHotkeyManager()
        hotkeyManager.register(
            onTogglePanel: { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    await self.handleTogglePanelForActiveTab()
                }
            },
            onQuickExcerpt: { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    await self.handleExcerptOrInsertReference()
                }
            }
        )

        menuBarController = MenuBarController(
            onTogglePanel: { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    await self.handleTogglePanelForActiveTab()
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
        promptBoardViewModel?.flushPendingSave()
    }

    private func handleTogglePanelForActiveTab() async {
        if promptBoardViewModel.activeTab == .promptBoard {
            if panelController.isVisible {
                promptBoardViewModel.flushPendingSave()
                panelController.hide()
            } else {
                panelController.showAndFocus()
                promptBoardViewModel.refreshPermissions()
                promptBoardViewModel.focusToken += 1
            }
            return
        }
        await viewModel.handleTogglePanel(panelController: panelController)
    }

    private func handleExcerptOrInsertReference() async {
        if promptBoardViewModel.activeTab == .promptBoard {
            await promptBoardViewModel.handleHotkeyInsertReference(panelController: panelController)
        } else {
            await viewModel.handleQuickExcerpt(panelController: panelController)
        }
    }

    private func openSettings() {
        if settingsWindow == nil {
            let settingsView = SettingsView(
                preferencesStore: preferencesStore,
                contextCapturer: contextCaptureService,
                promptBoardViewModel: promptBoardViewModel,
                draftStore: promptBoardDraftStore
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

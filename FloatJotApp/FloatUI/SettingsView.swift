import AppKit
import KeyboardShortcuts
import NoteCore
import SwiftUI

/// 偏好设置页：归档目录、全局快捷键、边缘把手、Prompt 白板设置、AI 提示词模板与系统权限引导。
public struct SettingsView: View {
    private let preferencesStore: PreferencesStoring
    private let contextCapturer: ContextCapturing
    private let promptBoardViewModel: PromptBoardViewModel?
    private let draftStore: PromptBoardDraftStoring

    @State private var notesDirectoryPath: String
    @State private var edgeHandleEnabled: Bool
    @State private var edgeHandleSide: EdgeSide
    @State private var promptTemplate: String
    @State private var promptBoardCopyMode: PromptCopyMode
    @State private var promptBoardTemplate: String
    @State private var permissionSnapshot: PermissionSnapshot
    @State private var showResetDraftConfirm = false
    @State private var draftResetFeedback: String?

    public init(
        preferencesStore: PreferencesStoring,
        contextCapturer: ContextCapturing,
        promptBoardViewModel: PromptBoardViewModel? = nil,
        draftStore: PromptBoardDraftStoring = FilePromptBoardDraftStore()
    ) {
        self.preferencesStore = preferencesStore
        self.contextCapturer = contextCapturer
        self.promptBoardViewModel = promptBoardViewModel
        self.draftStore = draftStore
        let current = preferencesStore.current
        _notesDirectoryPath = State(initialValue: current.notesDirectoryPath)
        _edgeHandleEnabled = State(initialValue: current.edgeHandleEnabled)
        _edgeHandleSide = State(initialValue: current.edgeHandleSide)
        _promptTemplate = State(initialValue: current.promptTemplate)
        _promptBoardCopyMode = State(initialValue: current.promptBoardCopyMode)
        _promptBoardTemplate = State(initialValue: current.promptBoardTemplate)
        _permissionSnapshot = State(initialValue: contextCapturer.checkPermissions())
    }

    public var body: some View {
        Form {
            Section("笔记归档目录") {
                HStack(spacing: 8) {
                    Text(notesDirectoryPath)
                        .font(.system(size: 12, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button("选择文件夹…") {
                        chooseNotesDirectory()
                    }

                    Button("在访达中打开") {
                        let url = URL(fileURLWithPath: notesDirectoryPath, isDirectory: true)
                        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(url)
                    }
                }
            }

            Section("全局快捷键") {
                HStack {
                    Text("唤出 / 隐藏浮窗")
                    Spacer()
                    KeyboardShortcuts.Recorder(for: .toggleFloatJot)
                }
                HStack {
                    Text("一键摘录选中文本")
                    Spacer()
                    KeyboardShortcuts.Recorder(for: .quickExcerpt)
                }
            }

            Section("屏幕边缘隐形把手") {
                Toggle("启用屏幕边缘隐形把手（悬停 180ms 微显，点击唤出）", isOn: $edgeHandleEnabled)
                    .onChange(of: edgeHandleEnabled) { _, newValue in
                        preferencesStore.update { $0.edgeHandleEnabled = newValue }
                    }

                Picker("停靠位置", selection: $edgeHandleSide) {
                    ForEach(EdgeSide.allCases, id: \.self) { side in
                        Text(side.displayName).tag(side)
                    }
                }
                .disabled(!edgeHandleEnabled)
                .onChange(of: edgeHandleSide) { _, newValue in
                    preferencesStore.update { $0.edgeHandleSide = newValue }
                }
            }

            Section("AI 提示词模板") {
                Text("可用占位符：{{book}}（书名）、{{author}}（作者）、{{source_url}}（链接）、{{notes}}（速记正文）")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                TextEditor(text: $promptTemplate)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(minHeight: 110)
                    .onChange(of: promptTemplate) { _, newValue in
                        preferencesStore.update { $0.promptTemplate = newValue }
                    }

                HStack {
                    Spacer()
                    Button("恢复默认模板") {
                        promptTemplate = PromptAssembler.defaultTemplate
                        preferencesStore.update { $0.promptTemplate = PromptAssembler.defaultTemplate }
                    }
                }
            }

            Section("Prompt 白板") {
                Picker("默认复制模式", selection: $promptBoardCopyMode) {
                    Text("引用模式（保留 @路径#章节）").tag(PromptCopyMode.reference)
                    Text("展开模式（替换为章节原文）").tag(PromptCopyMode.expand)
                }
                .onChange(of: promptBoardCopyMode) { _, newValue in
                    preferencesStore.update { $0.promptBoardCopyMode = newValue }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("白板草稿存储位置")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        Text(promptBoardViewModel?.draftStoragePath ?? draftStore.storageURL.path)
                            .font(.system(size: 11.5, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Button("在访达中打开") {
                            let url = URL(fileURLWithPath: promptBoardViewModel?.draftStoragePath ?? draftStore.storageURL.path)
                            let dir = url.deletingLastPathComponent()
                            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(dir)
                        }

                        Button("清空草稿", role: .destructive) {
                            showResetDraftConfirm = true
                        }
                    }

                    if let feedback = draftResetFeedback {
                        Text(feedback)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("白板自定义模板（可选；留空则直接复制白板原文，可用 {{prompt}} 指定插入位置）")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    TextEditor(text: $promptBoardTemplate)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(minHeight: 72)
                        .onChange(of: promptBoardTemplate) { _, newValue in
                            preferencesStore.update { $0.promptBoardTemplate = newValue }
                        }

                    HStack {
                        Spacer()
                        Button("清空模板") {
                            promptBoardTemplate = ""
                            preferencesStore.update { $0.promptBoardTemplate = "" }
                        }
                        .disabled(promptBoardTemplate.isEmpty)
                    }
                }
            }

            Section("系统权限状态") {
                HStack {
                    Label(
                        permissionSnapshot.accessibilityGranted ? "辅助功能：已授权" : "辅助功能：未授权（一键摘录与白板读取编辑器路径需此权限）",
                        systemImage: permissionSnapshot.accessibilityGranted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(permissionSnapshot.accessibilityGranted ? .green : .orange)
                    Spacer()
                    Button("打开辅助功能设置") {
                        contextCapturer.openSystemPermissionSettings(.accessibility)
                    }
                }

                HStack {
                    let deniedCount = permissionSnapshot.automationDeniedBrowsers.count
                    Label(
                        deniedCount == 0
                            ? "自动化（读取浏览器标签页）：正常 / 按需首次弹窗授权"
                            : "自动化：有 \(deniedCount) 个浏览器被拒绝",
                        systemImage: deniedCount == 0 ? "info.circle" : "exclamationmark.triangle.fill"
                    )
                    Spacer()
                    Button("打开自动化设置") {
                        contextCapturer.openSystemPermissionSettings(.automation(browserBundleID: "com.apple.Safari"))
                    }
                    Button("刷新状态") {
                        permissionSnapshot = contextCapturer.checkPermissions()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 580, height: 640)
        .confirmationDialog(
            "确定清空白板草稿？",
            isPresented: $showResetDraftConfirm,
            titleVisibility: .visible
        ) {
            Button("清空草稿", role: .destructive) {
                resetPromptBoardDraft()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("此操作会删除本地白板草稿文件并清空当前白板内容。")
        }
        .onAppear {
            permissionSnapshot = contextCapturer.checkPermissions()
            let current = preferencesStore.current
            promptBoardCopyMode = current.promptBoardCopyMode
            promptBoardTemplate = current.promptBoardTemplate
        }
        .task(id: permissionSnapshot.accessibilityGranted) {
            guard !permissionSnapshot.accessibilityGranted else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { break }
                let latest = contextCapturer.checkPermissions()
                permissionSnapshot = latest
                if latest.accessibilityGranted {
                    break
                }
            }
        }
    }

    private func chooseNotesDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: notesDirectoryPath, isDirectory: true)
        panel.prompt = "选择归档目录"

        if panel.runModal() == .OK, let url = panel.url {
            notesDirectoryPath = url.path
            preferencesStore.update { $0.notesDirectoryPath = url.path }
        }
    }

    private func resetPromptBoardDraft() {
        if let promptBoardViewModel {
            promptBoardViewModel.resetDraft()
            draftResetFeedback = "已清空白板草稿"
        } else {
            do {
                try draftStore.reset()
                draftResetFeedback = "已清空白板草稿"
            } catch {
                draftResetFeedback = "清空草稿失败：\(error.localizedDescription)"
            }
        }
    }
}

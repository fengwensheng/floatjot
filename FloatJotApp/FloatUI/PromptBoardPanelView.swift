import AppKit
import NoteCore
import SwiftUI

/// Prompt 白板标签页视图：编辑区（NSTextView 桥接）、插入引用/手动补路径、引用与展开复制模式切换。
public struct PromptBoardPanelView: View {
    @Bindable private var viewModel: PromptBoardViewModel
    @State private var showResetConfirm = false

    public init(viewModel: PromptBoardViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 0) {
            toolbarBar
            Divider().overlay(StationeryTheme.hairlineBorder)

            if let banner = viewModel.statusBannerMessage {
                statusBanner(message: banner)
            }

            if case let .error(message) = viewModel.saveState {
                errorBanner(message: message)
            }

            if let notice = viewModel.attachmentNoticeMessage {
                attachmentNoticeBar(message: notice) {
                    viewModel.attachmentNoticeMessage = nil
                }
            }

            if viewModel.manualPathPromptVisible {
                manualPathBar
                Divider().overlay(StationeryTheme.hairlineBorder)
            }

            editorArea
            if !viewModel.attachments.isEmpty {
                attachmentStrip
            }
            Divider().overlay(StationeryTheme.hairlineBorder)
            footerBar
        }
        .confirmationDialog(
            "确定清空白板草稿？",
            isPresented: $showResetConfirm,
            titleVisibility: .visible
        ) {
            Button("清空草稿", role: .destructive) {
                viewModel.resetDraft()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("此操作会清空当前白板内容与本地草稿文件，且不可撤销。")
        }
    }

    private var toolbarBar: some View {
        HStack(spacing: 8) {
            Button {
                viewModel.insertReference(at: viewModel.selectedRange)
            } label: {
                Label("插入章节引用", systemImage: "at")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("从当前 Typora / Markdown 编辑器选区插入 @路径#章节（也可按摘录快捷键触发）")

            Button {
                if viewModel.manualPathPromptVisible {
                    viewModel.dismissManualPathInput()
                } else {
                    viewModel.openManualPathInput()
                }
            } label: {
                Label("手动路径", systemImage: "folder")
                    .font(.system(size: 11.5))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("手动粘贴或选择本地 .md 文件路径")

            Spacer()

            if viewModel.referenceCount > 0 {
                Text("已引用 \(viewModel.referenceCount) 处")
                    .font(.system(size: 11))
                    .foregroundStyle(StationeryTheme.bookmarkAccent)
            }

            Button {
                showResetConfirm = true
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11.5))
            }
            .buttonStyle(.plain)
            .foregroundStyle(StationeryTheme.inkSecondary)
            .disabled(!hasBoardDraftContent)
            .help("清空白板草稿")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func statusBanner(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 11))
                .foregroundStyle(StationeryTheme.bookmarkAccent)
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(StationeryTheme.inkPrimary)
                .lineLimit(2)
            Spacer()
            if viewModel.isAccessibilityDenied {
                Button("前往授权") {
                    viewModel.openAccessibilitySettings()
                }
                .font(.system(size: 11, weight: .medium))
                .buttonStyle(.link)
            }
            Button {
                viewModel.dismissStatusBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10))
            }
            .buttonStyle(.plain)
            .foregroundStyle(StationeryTheme.inkSecondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(StationeryTheme.surfaceElevated)
    }

    private func errorBanner(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 11))
                .foregroundStyle(StationeryTheme.bookmarkAccent)
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(StationeryTheme.inkPrimary)
                .lineLimit(2)
            Spacer()
            Button {
                viewModel.saveState = .idle
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10))
            }
            .buttonStyle(.plain)
            .foregroundStyle(StationeryTheme.inkSecondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(StationeryTheme.surfaceElevated)
    }

    private var manualPathBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let hint = viewModel.manualPathHintFileName, !hint.isEmpty {
                Text("当前检测到窗口文件：\(hint)，请粘贴或选择其完整绝对路径")
                    .font(.system(size: 11))
                    .foregroundStyle(StationeryTheme.inkSecondary)
            }
            HStack(spacing: 6) {
                TextField(
                    "/绝对路径/文档.md",
                    text: $viewModel.manualPathInput
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11.5, design: .monospaced))
                .onSubmit {
                    viewModel.confirmManualPathInsertion()
                }

                Button("选择…") {
                    chooseMarkdownFile()
                }
                .controlSize(.small)

                Button("插入") {
                    viewModel.confirmManualPathInsertion()
                }
                .buttonStyle(.borderedProminent)
                .tint(StationeryTheme.bookmarkAccent)
                .controlSize(.small)
                .disabled(viewModel.manualPathInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(StationeryTheme.surfaceElevated.opacity(0.6))
    }

    private var editorArea: some View {
        NativeTextView(
            text: Binding(
                get: { viewModel.draftText },
                set: { viewModel.updateDraftText($0) }
            ),
            selectedRange: Binding(
                get: { viewModel.selectedRange },
                set: { viewModel.selectedRange = $0 }
            ),
            focusToken: viewModel.focusToken,
            placeholder: "在此组织要交给 AI 的 Prompt…（选中 Typora 章节后按摘录快捷键可插入 @路径#章节）",
            onPasteCommand: { viewModel.handlePasteCommand() }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    /// 轻量缩略图条：仅在草稿已有附件时出现（无附件不占位、不改变现有布局）。
    private var attachmentStrip: some View {
        DraftAttachmentList(items: viewModel.attachments) { id in
            viewModel.removeAttachment(id: id)
        }
    }

    /// 白板草稿是否非空：纯文本 / 仅图片（无文字）均视为非空可复制、可清空。
    private var hasBoardDraftContent: Bool {
        !viewModel.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !viewModel.attachments.isEmpty
    }

    /// 粘贴失败的可读提示（解码失败 / 暂存写入失败），不阻断编辑与下一次粘贴。
    private func attachmentNoticeBar(
        message: String,
        onDismiss: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 11))
                .foregroundStyle(StationeryTheme.bookmarkAccent)
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(StationeryTheme.inkPrimary)
                .lineLimit(2)
            Spacer()
            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10))
            }
            .buttonStyle(.plain)
            .foregroundStyle(StationeryTheme.inkSecondary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(StationeryTheme.surfaceElevated)
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            saveStatusLabel
            Spacer()

            if let feedback = viewModel.copyFeedbackMessage {
                Text(feedback)
                    .font(.system(size: 11))
                    .foregroundStyle(StationeryTheme.bookmarkAccent)
                    .transition(.opacity)
            }

            Picker(
                "复制模式",
                selection: Binding(
                    get: { viewModel.copyMode },
                    set: { viewModel.setCopyMode($0) }
                )
            ) {
                Text("引用").tag(PromptCopyMode.reference)
                Text("展开").tag(PromptCopyMode.expand)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 108)
            .help("引用：保留 @路径#章节；展开：替换为章节原文")

            Button {
                viewModel.copyToPasteboard()
            } label: {
                Label("复制给 AI", systemImage: "doc.on.doc")
            }
            .buttonStyle(.borderedProminent)
            .tint(StationeryTheme.bookmarkAccent)
            .controlSize(.small)
            .disabled(!hasBoardDraftContent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    @ViewBuilder
    private var saveStatusLabel: some View {
        switch viewModel.saveState {
        case .idle:
            Text("草稿自动保存")
                .font(.system(size: 11))
                .foregroundStyle(StationeryTheme.inkSecondary)
        case .saving:
            Text("保存中…")
                .font(.system(size: 11))
                .foregroundStyle(StationeryTheme.inkSecondary)
        case .saved:
            Text("草稿已保存")
                .font(.system(size: 11))
                .foregroundStyle(StationeryTheme.inkSecondary)
        case .error:
            Text("保存失败")
                .font(.system(size: 11))
                .foregroundStyle(StationeryTheme.bookmarkAccent)
        }
    }

    private func chooseMarkdownFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.prompt = "选择 Markdown 文件"
        if panel.runModal() == .OK, let url = panel.url {
            viewModel.manualPathInput = url.path
        }
    }
}

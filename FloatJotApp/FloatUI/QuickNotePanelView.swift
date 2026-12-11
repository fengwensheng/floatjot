import NoteCore
import SwiftUI

/// 浮窗主视图：纸张文房风格，支持「速记 / Prompt 白板」双标签无感切换。
public struct QuickNotePanelView: View {
    @Bindable private var viewModel: QuickNoteViewModel
    private let promptBoardViewModel: PromptBoardViewModel?
    private let onOpenSettings: () -> Void
    private let onClosePanel: () -> Void

    public init(
        viewModel: QuickNoteViewModel,
        promptBoardViewModel: PromptBoardViewModel? = nil,
        onOpenSettings: @escaping () -> Void,
        onClosePanel: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.promptBoardViewModel = promptBoardViewModel
        self.onOpenSettings = onOpenSettings
        self.onClosePanel = onClosePanel
    }

    private var activeTab: PanelTab {
        promptBoardViewModel?.activeTab ?? .quickNote
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let promptBoardVM = promptBoardViewModel {
                tabHeaderBar(promptBoardVM: promptBoardVM)
                Divider().overlay(StationeryTheme.hairlineBorder)
            }

            if activeTab == .promptBoard, let promptBoardVM = promptBoardViewModel {
                PromptBoardPanelView(viewModel: promptBoardVM)
            } else {
                quickNoteContent
            }
        }
        .background(StationeryTheme.paperBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(StationeryTheme.hairlineBorder, lineWidth: 1)
        )
    }

    private func tabHeaderBar(promptBoardVM: PromptBoardViewModel) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(PanelTab.allCases, id: \.self) { tab in
                    let isSelected = promptBoardVM.activeTab == tab
                    Button {
                        if tab == .promptBoard {
                            viewModel.flushPendingSave()
                        }
                        promptBoardVM.selectTab(tab)
                        if tab == .quickNote {
                            viewModel.focusToken += 1
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab == .quickNote ? "book.closed" : "text.quote")
                                .font(.system(size: 11))
                            Text(tab.displayName)
                                .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(
                            isSelected
                                ? StationeryTheme.bookmarkAccent.opacity(0.14)
                                : Color.clear
                        )
                        .foregroundStyle(
                            isSelected
                                ? StationeryTheme.bookmarkAccent
                                : StationeryTheme.inkSecondary
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 4)

            if activeTab == .quickNote {
                Button {
                    viewModel.startNewEntry()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(StationeryTheme.inkSecondary)
                .help("新建一条速记")
            }

            Button {
                onOpenSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12))
            }
            .buttonStyle(.plain)
            .foregroundStyle(StationeryTheme.inkSecondary)
            .help("偏好设置")

            Button {
                onClosePanel()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(StationeryTheme.inkSecondary)
            .help("收起浮窗 (Esc)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private var quickNoteContent: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().overlay(StationeryTheme.hairlineBorder)

            if let banner = viewModel.permissionBannerMessage {
                bannerBar(message: banner, actionTitle: "前往授权") {
                    viewModel.openBannerPermissionSettings()
                } onDismiss: {
                    viewModel.dismissPermissionBanner()
                }
            }

            if case let .error(message) = viewModel.saveState {
                bannerBar(message: message, actionTitle: "重选目录") {
                    onOpenSettings()
                } onDismiss: {
                    viewModel.saveState = .idle
                }
            }

            if viewModel.unorganizedEntries.count >= 2 {
                unorganizedSwitcherBar
                Divider().overlay(StationeryTheme.hairlineBorder)
            }

            editorArea
            Divider().overlay(StationeryTheme.hairlineBorder)
            footerBar
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "book.closed")
                .font(.system(size: 13))
                .foregroundStyle(StationeryTheme.bookmarkAccent)

            TextField(
                "书名",
                text: Binding(
                    get: { viewModel.bookTitle },
                    set: { viewModel.updateBookTitle($0) }
                )
            )
            .textFieldStyle(.plain)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(StationeryTheme.inkPrimary)

            Text("·")
                .foregroundStyle(StationeryTheme.inkSecondary)

            TextField(
                "章节（可选）",
                text: Binding(
                    get: { viewModel.chapter },
                    set: { viewModel.updateChapter($0) }
                )
            )
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(StationeryTheme.inkSecondary)
            .frame(maxWidth: 150)

            Spacer(minLength: 4)

            if promptBoardViewModel == nil {
                Button {
                    viewModel.startNewEntry()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(StationeryTheme.inkSecondary)
                .help("新建一条速记")

                Button {
                    onOpenSettings()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 12))
                }
                .buttonStyle(.plain)
                .foregroundStyle(StationeryTheme.inkSecondary)
                .help("偏好设置")

                Button {
                    onClosePanel()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(StationeryTheme.inkSecondary)
                .help("收起浮窗 (Esc)")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func bannerBar(
        message: String,
        actionTitle: String,
        onAction: @escaping () -> Void,
        onDismiss: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 11))
                .foregroundStyle(StationeryTheme.bookmarkAccent)
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(StationeryTheme.inkPrimary)
                .lineLimit(2)
            Spacer()
            Button(actionTitle, action: onAction)
                .font(.system(size: 11, weight: .medium))
                .buttonStyle(.link)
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

    private var unorganizedSwitcherBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text("未整理:")
                    .font(.system(size: 11))
                    .foregroundStyle(StationeryTheme.inkSecondary)

                ForEach(Array(viewModel.unorganizedEntries.enumerated()), id: \.element.id) { idx, entry in
                    let isSelected = entry.id == viewModel.currentEntry.id
                    Button {
                        viewModel.selectEntry(entry)
                    } label: {
                        Text("#\(idx + 1) \(entryPreviewTitle(entry))")
                            .font(.system(size: 11))
                            .lineLimit(1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(isSelected ? StationeryTheme.bookmarkAccent.opacity(0.16) : StationeryTheme.surfaceElevated)
                            .foregroundStyle(isSelected ? StationeryTheme.bookmarkAccent : StationeryTheme.inkPrimary)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
        }
    }

    private var editorArea: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let quote = viewModel.currentEntry.quote, !quote.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(StationeryTheme.bookmarkAccent)
                        .frame(width: 2.5)

                    Text(quote)
                        .font(.system(size: 12.5))
                        .foregroundStyle(StationeryTheme.inkSecondary)
                        .lineLimit(5)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button {
                        viewModel.updateQuote(nil)
                    } label: {
                        Image(systemName: "xmark.circle")
                            .font(.system(size: 11))
                            .foregroundStyle(StationeryTheme.inkSecondary)
                    }
                    .buttonStyle(.plain)
                    .help("移除原文引用")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(StationeryTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            NativeTextView(
                text: Binding(
                    get: { viewModel.currentEntry.thought },
                    set: { viewModel.updateThought($0) }
                ),
                focusToken: viewModel.focusToken,
                placeholder: "写下此刻的想法…（无需手写 Markdown 语法）"
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            saveStatusLabel
            Spacer()

            if let feedback = viewModel.copyFeedbackMessage {
                Text(feedback)
                    .font(.system(size: 11))
                    .foregroundStyle(StationeryTheme.bookmarkAccent)
                    .transition(.opacity)
            }

            Button("仅当前条") {
                viewModel.copyForAI(mode: .currentEntryOnly)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(viewModel.currentEntry.isEmpty)
            .help("仅复制当前正在编辑的这一条")

            Button {
                viewModel.copyForAI(mode: .allUnorganized)
            } label: {
                let count = viewModel.unorganizedEntries.count
                Label(
                    count > 0 ? "复制给 AI (\(count)条)" : "复制给 AI",
                    systemImage: "doc.on.doc"
                )
            }
            .buttonStyle(.borderedProminent)
            .tint(StationeryTheme.bookmarkAccent)
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    @ViewBuilder
    private var saveStatusLabel: some View {
        switch viewModel.saveState {
        case .idle:
            Text("未整理 \(viewModel.unorganizedEntries.count) 条")
                .font(.system(size: 11))
                .foregroundStyle(StationeryTheme.inkSecondary)
        case .saving:
            Text("保存中…")
                .font(.system(size: 11))
                .foregroundStyle(StationeryTheme.inkSecondary)
        case .saved:
            Text("已自动归档 · 未整理 \(viewModel.unorganizedEntries.count) 条")
                .font(.system(size: 11))
                .foregroundStyle(StationeryTheme.inkSecondary)
        case .error:
            Text("保存失败")
                .font(.system(size: 11))
                .foregroundStyle(StationeryTheme.bookmarkAccent)
        }
    }

    private func entryPreviewTitle(_ entry: QuickNoteEntry) -> String {
        let source = entry.thought.trimmingCharacters(in: .whitespacesAndNewlines)
        if !source.isEmpty {
            return String(source.prefix(12))
        }
        if let quote = entry.quote?.trimmingCharacters(in: .whitespacesAndNewlines), !quote.isEmpty {
            return String(quote.prefix(12))
        }
        return "新速记"
    }
}

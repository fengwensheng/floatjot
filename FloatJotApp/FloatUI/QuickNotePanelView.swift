import NoteCore
import SwiftUI

/// 浮窗元数据条的展示状态（design 2.3 用户操作路径与交互契约）。
/// 只做纯值判定，便于集成测试直接断言三种模式的头部字段分支；
/// 实际 SwiftUI 渲染在 `QuickNotePanelView.headerBar`。
public struct QuickNoteMetadataBarState: Equatable, Sendable {
    /// 闪念模式下分段开关已显示「闪念」，头部补充提示改用该文案，避免相邻重复展示「闪念」字样。
    public static let flashModeHintText = "不读取前台应用"

    public enum ContextFields: Equatable, Sendable {
        /// v1 读书头部：书名 + 章节（与冻结行为一致，不显示来源标签）。
        case reading(bookTitle: String, chapter: String)
        /// 非阅读降级：来源标签「Agent 对话 · <应用名>」+ 「会话主题」输入。
        case agentConversation(sourceBadge: String, topic: String, topicPlaceholder: String)
        /// 闪念：仅显示「闪念」来源标签，隐藏章节与主题输入。
        case flash(sourceBadge: String)
    }

    public var mode: ContextMode
    public var fields: ContextFields

    public init(mode: ContextMode, fields: ContextFields) {
        self.mode = mode
        self.fields = fields
    }

    public var showsBookField: Bool {
        if case .reading = fields { return true }
        return false
    }

    public var showsChapterField: Bool {
        if case .reading = fields { return true }
        return false
    }

    public var showsTopicField: Bool {
        if case .agentConversation = fields { return true }
        return false
    }

    public var sourceBadgeText: String? {
        switch fields {
        case .reading:
            return nil
        case let .agentConversation(sourceBadge, _, _):
            return sourceBadge
        case let .flash(sourceBadge):
            return sourceBadge
        }
    }
}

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

            if let notice = viewModel.attachmentNoticeMessage {
                attachmentNoticeBar(message: notice) {
                    viewModel.attachmentNoticeMessage = nil
                }
            }

            if viewModel.unorganizedEntries.count >= 2 {
                unorganizedSwitcherBar
                Divider().overlay(StationeryTheme.hairlineBorder)
            }

            editorArea
            if !viewModel.attachments.isEmpty {
                attachmentStrip
            }
            Divider().overlay(StationeryTheme.hairlineBorder)
            footerBar
        }
    }

    /// 轻量缩略图条：仅在当前会话已有附件时出现（无附件不占位、不改变现有布局）。
    private var attachmentStrip: some View {
        DraftAttachmentList(items: viewModel.attachments) { id in
            viewModel.removeAttachment(id: id)
        }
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

    private var headerBar: some View {
        HStack(spacing: 8) {
            contextModeSwitch

            Divider()
                .frame(height: 14)
                .overlay(StationeryTheme.hairlineBorder)

            headerContextFields

            trailingHeaderControls
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    /// 「跟随应用 / 闪念」分段开关：点选即写入偏好（REQ-201 / AC-201）。
    private var contextModeSwitch: some View {
        HStack(spacing: 2) {
            contextModeSegment(.followFrontmost, title: "跟随应用", systemImage: "macwindow")
            contextModeSegment(.flash, title: "闪念", systemImage: "bolt")
        }
        .padding(2)
        .background(StationeryTheme.surfaceElevated)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("FloatJot.ContextModeSwitch")
        .help("上下文模式：跟随应用识别阅读 / Agent 对话；闪念不读取任何前台信息")
    }

    private func contextModeSegment(_ mode: ContextMode, title: String, systemImage: String) -> some View {
        let isSelected = viewModel.contextMode == mode
        return Button {
            guard viewModel.contextMode != mode else { return }
            Task { @MainActor in
                await viewModel.switchContextMode(mode)
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: systemImage)
                    .font(.system(size: 10))
                Text(title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(isSelected ? StationeryTheme.bookmarkAccent.opacity(0.16) : Color.clear)
            .foregroundStyle(isSelected ? StationeryTheme.bookmarkAccent : StationeryTheme.inkSecondary)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(
            mode == .flash ? "FloatJot.ContextModeFlash" : "FloatJot.ContextModeFollowFrontmost"
        )
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    @ViewBuilder
    private var headerContextFields: some View {
        switch viewModel.metadataBarState.fields {
        case .reading:
            readingContextFields()
        case let .agentConversation(sourceBadge, topic, topicPlaceholder):
            nonReadingContextFields(
                sourceBadge: sourceBadge,
                topic: topic,
                topicPlaceholder: topicPlaceholder
            )
        case let .flash(sourceBadge):
            flashModeIndicator(sourceBadge: sourceBadge)
            Spacer(minLength: 4)
        }
    }

    @ViewBuilder
    private func readingContextFields() -> some View {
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
        .frame(maxWidth: 110)

        Spacer(minLength: 4)
    }

    /// 非阅读降级：显示来源标签「Agent 对话 · <应用名>」+ 「会话主题」输入（REQ-202）。
    @ViewBuilder
    private func nonReadingContextFields(
        sourceBadge: String,
        topic: String,
        topicPlaceholder: String
    ) -> some View {
        Image(systemName: "bubble.left.and.text.bubble.right")
            .font(.system(size: 12))
            .foregroundStyle(StationeryTheme.bookmarkAccent)

        sourceBadgeView(sourceBadge)

        TextField(
            topicPlaceholder,
            text: Binding(
                get: { viewModel.agentTopic },
                set: { viewModel.updateAgentTopic($0) }
            )
        )
        .textFieldStyle(.plain)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(StationeryTheme.inkPrimary)
        .accessibilityIdentifier("FloatJot.AgentTopicField")

        Spacer(minLength: 4)
    }

    /// 闪念模式头部提示：选中态分段开关已显示「闪念」，此处仅用轻量胶囊说明零权限语义，
    /// 避免「⚡ 闪念 | 闪念」视觉重复；保留 `FloatJot.SourceBadge` 可访问性标识与「闪念」语义标签。
    private func flashModeIndicator(sourceBadge: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "lock.shield")
                .font(.system(size: 10))
            Text(QuickNoteMetadataBarState.flashModeHintText)
                .font(.system(size: 11))
        }
        .foregroundStyle(StationeryTheme.inkSecondary)
        .lineLimit(1)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(StationeryTheme.surfaceElevated)
        .clipShape(Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("FloatJot.SourceBadge")
        .accessibilityLabel("闪念模式：\(sourceBadge)，\(QuickNoteMetadataBarState.flashModeHintText)")
        .help("闪念模式不读取任何前台窗口标题、URL 或选区，零系统权限依赖")
    }

    private func sourceBadgeView(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(StationeryTheme.bookmarkAccent)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(StationeryTheme.bookmarkAccent.opacity(0.12))
            .clipShape(Capsule())
            .accessibilityIdentifier("FloatJot.SourceBadge")
            .help("当前条目来源：\(text)")
    }

    @ViewBuilder
    private var trailingHeaderControls: some View {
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
                placeholder: "写下此刻的想法…（无需手写 Markdown 语法）",
                onPasteCommand: { viewModel.handlePasteCommand() }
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
            .disabled(!viewModel.hasDraftContent)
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
        let source = Self.displayableThought(from: entry.thought)
        if !source.isEmpty {
            return String(source.prefix(12))
        }
        if let quote = entry.quote?.trimmingCharacters(in: .whitespacesAndNewlines), !quote.isEmpty {
            return String(quote.prefix(12))
        }
        if entry.thought.contains("![") {
            return "图片"
        }
        return "新速记"
    }

    /// 条目切换芯片预览：剥离归档写入的 `![](assets/...)` 图片引用行，避免仅图片条目只显示路径片段。
    private static func displayableThought(from thought: String) -> String {
        thought
            .components(separatedBy: "\n")
            .filter { line in
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                return !(trimmed.hasPrefix("![") && trimmed.contains("](") && trimmed.hasSuffix(")"))
            }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

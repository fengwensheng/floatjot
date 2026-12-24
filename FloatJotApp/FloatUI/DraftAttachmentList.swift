import AppKit
import NoteCore
import SwiftUI

/// 草稿附件的视图状态：占位中（`reference == nil`）→ 就绪（有 `reference` 与缩略图）。
public struct DraftAttachmentItem: Identifiable, Equatable {
    public let id: String
    public var reference: AttachmentReference?
    public var thumbnail: NSImage?
    public var failureMessage: String?

    public init(
        id: String = UUID().uuidString,
        reference: AttachmentReference? = nil,
        thumbnail: NSImage? = nil,
        failureMessage: String? = nil
    ) {
        self.id = id
        self.reference = reference
        self.thumbnail = thumbnail
        self.failureMessage = failureMessage
    }

    /// 是否已完成归一化 / 暂存 / 缩略图（占位态为 `false`）。
    public var isReady: Bool { reference != nil }

    public static func == (lhs: DraftAttachmentItem, rhs: DraftAttachmentItem) -> Bool {
        lhs.id == rhs.id
            && lhs.reference == rhs.reference
            && lhs.failureMessage == rhs.failureMessage
            && lhs.thumbnail === rhs.thumbnail
    }
}

/// 后台准备完成后回传主线程的附件结果（`NSImage` 仅在主线程消费，跨线程搬运只读引用）。
public struct PreparedAttachment: @unchecked Sendable {
    public let reference: AttachmentReference
    public let thumbnail: NSImage?
    public let stagedFileURL: URL

    public init(reference: AttachmentReference, thumbnail: NSImage?, stagedFileURL: URL) {
        self.reference = reference
        self.thumbnail = thumbnail
        self.stagedFileURL = stagedFileURL
    }
}

/// 轻量缩略图条：只展示缩略图与右上角 `×` 移除按钮。
///
/// - 固定高度 + 横向 `ScrollView`，占位块与就绪缩略图同尺寸，避免占位替换为就绪时重排；
/// - 不展示文件名 / 尺寸 / 体积 / 引用行，不新增上传或管理入口；
/// - 禁用 `minWidth` + `maxWidth` 组合与 `.layoutPriority`（`docs/pitfalls.md` #4：AppKit 宿主易触发约束循环崩溃）。
public struct DraftAttachmentList: View {
    /// 单张缩略图宽度。
    public static let thumbnailWidth: CGFloat = 78
    /// 单张缩略图高度。
    public static let thumbnailHeight: CGFloat = 58
    /// 缩略图间距（对齐原型 v2 `.thumb-strip` gap）。
    public static let thumbnailSpacing: CGFloat = 12
    /// 缩略图条固定高度（缩略图 + 上下留白，容纳悬浮的 `×` 按钮）。
    public static let stripHeight: CGFloat = thumbnailHeight + 12

    private let items: [DraftAttachmentItem]
    private let onRemove: (String) -> Void

    public init(items: [DraftAttachmentItem], onRemove: @escaping (String) -> Void) {
        self.items = items
        self.onRemove = onRemove
    }

    public var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Self.thumbnailSpacing) {
                ForEach(items) { item in
                    DraftAttachmentThumbnail(item: item, onRemove: onRemove)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .frame(height: Self.stripHeight)
        .accessibilityIdentifier("FloatJot.AttachmentStrip")
    }
}

private struct DraftAttachmentThumbnail: View {
    let item: DraftAttachmentItem
    let onRemove: (String) -> Void

    private var cornerRadius: CGFloat { 9 }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            content
                .frame(width: DraftAttachmentList.thumbnailWidth, height: DraftAttachmentList.thumbnailHeight)
                .background(StationeryTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(StationeryTheme.hairlineBorder, lineWidth: 1)
                )

            Button {
                onRemove(item.id)
            } label: {
                Text("×")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(StationeryTheme.inkSecondary)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(StationeryTheme.paperBackground))
                    .overlay(Circle().stroke(StationeryTheme.hairlineBorder, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .offset(x: 5, y: -5)
            .help("移除图片")
            .accessibilityLabel("移除图片")
            .accessibilityIdentifier("FloatJot.AttachmentRemove")
        }
        .frame(width: DraftAttachmentList.thumbnailWidth, height: DraftAttachmentList.thumbnailHeight)
        .accessibilityIdentifier("FloatJot.AttachmentItem")
    }

    @ViewBuilder
    private var content: some View {
        if let thumbnail = item.thumbnail {
            Image(nsImage: thumbnail)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else if item.failureMessage != nil {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 14))
                .foregroundStyle(StationeryTheme.bookmarkAccent)
        } else {
            ProgressView()
                .controlSize(.small)
        }
    }
}

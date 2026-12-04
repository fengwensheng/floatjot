import Foundation

public protocol BookTitleParsing: Sendable {
    func parse(windowTitle: String?, url: String?, appName: String?, bundleIdentifier: String?) -> ReadingContext
}

/// 识别微信读书网页版与通用浏览器的标题与 URL。
public struct BookTitleParser: BookTitleParsing, Sendable {
    private static let browserSuffixPatterns: [String] = [
        " - Google Chrome",
        " — Google Chrome",
        " - Microsoft Edge",
        " — Microsoft Edge",
        " - Brave",
        " — Brave",
        " - Arc",
        " — Arc",
        " — Safari",
        " - Safari"
    ]

    public init() {}

    public func parse(
        windowTitle: String?,
        url: String?,
        appName: String?,
        bundleIdentifier: String?
    ) -> ReadingContext {
        let normalizedApp = (appName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedURL = normalizeOptional(url)
        let rawTitle = (windowTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        guard !rawTitle.isEmpty else {
            return .unclassified(
                sourceApp: normalizedApp,
                bundleIdentifier: bundleIdentifier,
                sourceURL: normalizedURL
            )
        }

        let strippedBrowser = stripBrowserSuffix(from: rawTitle)
        let isWeRead = isWeReadSource(title: strippedBrowser, url: normalizedURL)

        if isWeRead {
            return parseWeRead(
                title: strippedBrowser,
                url: normalizedURL,
                appName: normalizedApp,
                bundleIdentifier: bundleIdentifier
            )
        }

        let cleaned = strippedBrowser.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            return .unclassified(
                sourceApp: normalizedApp,
                bundleIdentifier: bundleIdentifier,
                sourceURL: normalizedURL
            )
        }

        return ReadingContext(
            sourceApp: normalizedApp,
            bundleIdentifier: bundleIdentifier,
            bookTitle: cleaned,
            chapter: nil,
            sourceURL: normalizedURL,
            isFallbackUnclassified: false
        )
    }

    private func stripBrowserSuffix(from title: String) -> String {
        var result = title
        for suffix in Self.browserSuffixPatterns {
            if result.hasSuffix(suffix) {
                result = String(result.dropLast(suffix.count))
                break
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func isWeReadSource(title: String, url: String?) -> Bool {
        if let url, url.localizedCaseInsensitiveContains("weread.qq.com") {
            return true
        }
        return title.hasSuffix("微信读书")
    }

    private func parseWeRead(
        title: String,
        url: String?,
        appName: String,
        bundleIdentifier: String?
    ) -> ReadingContext {
        var working = title
        for sep in [" - 微信读书", " — 微信读书", " | 微信读书", "-微信读书", "微信读书"] {
            if working.hasSuffix(sep) {
                working = String(working.dropLast(sep.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }

        guard !working.isEmpty else {
            return .unclassified(
                sourceApp: appName,
                bundleIdentifier: bundleIdentifier,
                sourceURL: url
            )
        }

        let parts: [String]
        if working.contains(" - ") {
            parts = working.components(separatedBy: " - ")
        } else if working.contains(" — ") {
            parts = working.components(separatedBy: " — ")
        } else if working.contains(" | ") {
            parts = working.components(separatedBy: " | ")
        } else {
            parts = working.components(separatedBy: "-")
        }
        let cleanParts = parts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if cleanParts.count >= 3 {
            // 微信读书网页版标准四段式：<书名> - <章节> - <作者> - 微信读书（末尾微信读书已剥离）
            let book = cleanParts[0]
            let chapter = cleanParts[1]
            let author = cleanParts.dropFirst(2).joined(separator: " - ")
            return ReadingContext(
                sourceApp: appName,
                bundleIdentifier: bundleIdentifier,
                bookTitle: book,
                chapter: chapter.isEmpty ? nil : chapter,
                author: author.isEmpty ? nil : author,
                sourceURL: url,
                isFallbackUnclassified: false
            )
        } else if cleanParts.count == 2 {
            if looksLikeChapter(cleanParts[0]) && !looksLikeChapter(cleanParts[1]) {
                let chapter = cleanParts[0]
                let book = cleanParts[1]
                return ReadingContext(
                    sourceApp: appName,
                    bundleIdentifier: bundleIdentifier,
                    bookTitle: book,
                    chapter: chapter,
                    sourceURL: url,
                    isFallbackUnclassified: false
                )
            } else {
                let book = cleanParts[0]
                let chapter = cleanParts[1]
                return ReadingContext(
                    sourceApp: appName,
                    bundleIdentifier: bundleIdentifier,
                    bookTitle: book,
                    chapter: chapter.isEmpty ? nil : chapter,
                    sourceURL: url,
                    isFallbackUnclassified: false
                )
            }
        }

        return ReadingContext(
            sourceApp: appName,
            bundleIdentifier: bundleIdentifier,
            bookTitle: working,
            chapter: nil,
            sourceURL: url,
            isFallbackUnclassified: false
        )
    }

    private func looksLikeChapter(_ segment: String) -> Bool {
        let pattern = #"^(第.{1,12}[章节回部篇卷集]|Chapter\s+\d+|\d+(\.\d+)*\s+|[一二三四五六七八九十百]+[ 、.·]|序言?|前言|引言|导言|后记|尾声|结语|目录)"#
        return segment.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private func normalizeOptional(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

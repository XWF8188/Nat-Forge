import SwiftUI
import UIKit
import AVKit
import AVFoundation
import PDFKit
import ImageIO
import Combine

// MARK: - 附件直接显示（消息内 / 待发区）
//
// Wentao 要求：不要点开看，要直接能看。图片直接显示图片本身，
// 视频内嵌播放，文件直接显示页图/正文/转写；点开大图只是附加。
// 原文件只存本地 AIWorkspace 供直接显示，不新增发送给模型的内容。

enum AIAttachmentDisplayCategory: Equatable {
    case image, video, pdf, audio, text, unrecognized
}

struct AIAttachmentVisibleText: Equatable {
    var text: String
    var truncated: Bool
}

enum AIAttachmentDisplayLogic {
    /// 附件卡正文预览上限：完整正文随消息发送不变，卡内
    /// 只预览约 300 字防刷屏整屏、镜头乱跳。
    static let maxVisibleTextChars = 300
    static let audioExtensions: Set<String> = [
        "mp3", "m4a", "wav", "aac", "caf", "flac", "aiff", "amr",
    ]

    static func category(for attachment: AIAttachment) -> AIAttachmentDisplayCategory {
        // 敏感附件不直显：图片/视频/PDF/音频一律降为文件卡
        // 只显拦截说明（此前只抑制文本/转写，视觉内容漏显）。
        if AIAttachmentLoader.isSensitiveAttachment(attachment) {
            return .unrecognized
        }
        if attachment.kind == .image { return .image }
        if attachment.kind == .video { return .video }
        let ext = (attachment.name as NSString).pathExtension.lowercased()
        let mime = attachment.mimeType.lowercased()
        if ext == "pdf" || mime == "application/pdf" { return .pdf }
        if mime.hasPrefix("audio/") || audioExtensions.contains(ext) {
            return .audio
        }
        if let text = attachment.textContent, hasNonWhitespace(text) {
            return .text
        }
        if let transcript = attachment.transcript,
           hasNonWhitespace(transcript) {
            return .audio
        }
        return .unrecognized
    }

    /// 非空判断只扫开头一段，避免 body/分类对 6 万字全文 trim。
    /// 抽取正文/转写正常都在开头有内容；纯空白或开头超长空白按无内容。
    static func hasNonWhitespace(_ text: String?,
                                 scanLimit: Int = 8_192) -> Bool {
        guard let text, scanLimit > 0 else { return false }
        return text.prefix(scanLimit).contains {
            !$0.isWhitespace
        }
    }

    /// 视频海报保底：播放器 item 未就绪前海报盖住黑底，
    /// 就绪后撤海报露真实画面；无海报帧时不盖。
    static func shouldShowVideoPoster(isReady: Bool,
                                      hasPoster: Bool) -> Bool {
        hasPoster && !isReady
    }

    /// 是否需要 seek 到首帧附近出图再撤海报：未就绪、未在
    /// 播放、进度还在开头才 seek；已播放/已seek 过不拉回
    /// 开头，画面已在显示可直接撤海报。
    static func shouldSeekForPoster(isReady: Bool, isPlaying: Bool,
                                    currentSeconds: Double) -> Bool {
        !isReady && !isPlaying && currentSeconds < 0.1
    }

    /// seek 完成是否可撤海报：必须 seek 成功、代次未变
    /// （未切视频/未 teardown）、且仍是同一播放器；失败
    /// 保留海报不露黑屏，旧 completion 不串扰新视频。
    static func shouldRevealPoster(seekFinished: Bool,
                                   generationMatches: Bool,
                                   samePlayer: Bool) -> Bool {
        seekFinished && generationMatches && samePlayer
    }

    /// 视频进度比例（0...1），时长未知或非法时为 0。
    static func videoProgress(currentSeconds: Double,
                              durationSeconds: Double) -> Double {
        guard durationSeconds.isFinite, durationSeconds > 0,
              currentSeconds.isFinite, currentSeconds > 0 else { return 0 }
        return min(currentSeconds / durationSeconds, 1)
    }

    static func formattedByteCount(_ byteCount: Int?) -> String? {
        guard let byteCount, byteCount > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: Int64(byteCount),
                                         countStyle: .file)
    }

    static func formattedDuration(_ seconds: Double?) -> String? {
        guard let seconds, seconds.isFinite, seconds > 0 else { return nil }
        let total = Int(seconds.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    /// 相对路径只允许 AIWorkspace 内的普通路径段，拒绝绝对路径与穿越。
    static func isSafeRelativePath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"),
              !path.contains("\0") else { return false }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return !parts.isEmpty && parts.allSatisfy {
            !$0.isEmpty && $0 != "." && $0 != ".."
        }
    }

    static func resolvedURL(relativePath: String, workspaceURL: URL) -> URL? {
        guard isSafeRelativePath(relativePath) else { return nil }
        let workspace = workspaceURL.resolvingSymlinksInPath()
            .standardizedFileURL
        let resolved = workspace.appendingPathComponent(relativePath)
            .resolvingSymlinksInPath().standardizedFileURL
        guard resolved.path.hasPrefix(workspace.path + "/") else { return nil }
        return resolved
    }

    /// 旧 previewPath 只允许落在已知目录内（临时目录 / AIWorkspace /
    /// Documents/Inbox 文件选择器拷贝区），符号链接解析后校验前缀；
    /// 伪造备份指向沙盒其它可读文件一律拒绝，走降级显示。
    static func allowedPreviewURL(path: String,
                                  allowedRoots: [URL]) -> URL? {
        guard !path.isEmpty, path.hasPrefix("/"), !path.contains("\0")
        else { return nil }
        let resolved = URL(fileURLWithPath: path)
            .resolvingSymlinksInPath().standardizedFileURL
        for root in allowedRoots {
            let rootPath = root.resolvingSymlinksInPath()
                .standardizedFileURL.path
            if resolved.path.hasPrefix(rootPath + "/") {
                return resolved
            }
        }
        return nil
    }

    /// 存储名只用 UUID + 扩展名：原文件名（可能含敏感信息）不落盘，
    /// 显示名仍用附件模型里的 name。
    static func uniqueStoredFileName(originalName: String, id: UUID) -> String {
        let rawExt = (originalName as NSString).pathExtension.lowercased()
        let ext = String(rawExt.filter { $0.isLetter || $0.isNumber }
            .prefix(10))
        return ext.isEmpty ? id.uuidString : "\(id.uuidString).\(ext)"
    }

    static func visibleText(_ text: String, limit: Int) -> AIAttachmentVisibleText {
        guard limit > 0 else {
            return AIAttachmentVisibleText(text: text, truncated: false)
        }
        // 只取 limit+1 个字判截断，不 count 全文。
        let head = text.prefix(limit + 1)
        guard head.count > limit else {
            return AIAttachmentVisibleText(text: text, truncated: false)
        }
        return AIAttachmentVisibleText(text: String(head.prefix(limit)),
                                       truncated: true)
    }

    /// 候选原文件里已无任何现存引用的一批（删除前引用计数判定）。
    static func orphanedStoredPaths(candidates: Set<String>,
                                    retainedPaths: Set<String>) -> Set<String> {
        candidates.subtracting(retainedPaths)
    }
}

// MARK: - 原文件本地存储（AIWorkspace，缓存清理可清）

enum AIAttachmentFileStore {
    struct StoredFile: Equatable, Sendable {
        var relativePath: String
        var byteCount: Int?
    }

    static var workspaceURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory,
                                            in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return docs.appendingPathComponent("AIWorkspace", isDirectory: true)
    }

    private static var attachmentsDirectoryURL: URL {
        workspaceURL.appendingPathComponent("Attachments", isDirectory: true)
    }

    /// 目录与原文件统一文件保护 + 排除 iCloud 备份：原文件只供本机
    /// 直接显示，不进备份；恢复到新机后走已保存内容降级显示。
    private static func applyProtection(to url: URL) throws {
        try FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType
                .completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path)
        var mutableURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try mutableURL.setResourceValues(values)
    }

    /// 旧测试版已存原文件（原名落盘、无保护）每进程补一次保护与
    /// 排除备份；不改名，免得已有会话的相对路径失效。
    private static let protectExistingFiles: Void = {
        let dir = attachmentsDirectoryURL
        guard let names = try? FileManager.default
            .contentsOfDirectory(atPath: dir.path) else { return }
        for name in names {
            try? applyProtection(to: dir.appendingPathComponent(name))
        }
    }()

    /// 复制原文件到 AIWorkspace/Attachments/<UUID.扩展名>，返回相对路径。
    /// 只为本地直接显示；保护/排除备份设置失败则删副本返回 nil，
    /// 不留无保护的长期原文件。附件仍按原有内容发送。
    static func storeCopy(from url: URL, originalName: String) -> StoredFile? {
        let fm = FileManager.default
        let dir = attachmentsDirectoryURL
        var dest: URL?
        do {
            try fm.createDirectory(
                at: dir, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType
                    .completeUntilFirstUserAuthentication])
            _ = protectExistingFiles
            try applyProtection(to: workspaceURL)
            try applyProtection(to: dir)
            let fileName = AIAttachmentDisplayLogic.uniqueStoredFileName(
                originalName: originalName, id: UUID())
            let destination = dir.appendingPathComponent(fileName)
            dest = destination
            try fm.copyItem(at: url, to: destination)
            try applyProtection(to: destination)
            let size = (try? destination.resourceValues(
                forKeys: [.fileSizeKey]))?.fileSize
            return StoredFile(relativePath: "Attachments/\(fileName)",
                              byteCount: size)
        } catch {
            if let dest { try? fm.removeItem(at: dest) }
            return nil
        }
    }

    /// 旧 previewPath 允许的已知目录：临时目录、AIWorkspace、
    /// Documents/Inbox（文件选择器 asCopy 拷贝区）。
    private static var allowedPreviewRoots: [URL] {
        var roots = [FileManager.default.temporaryDirectory, workspaceURL]
        if let docs = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask).first {
            roots.append(docs.appendingPathComponent("Inbox",
                                                     isDirectory: true))
        }
        return roots
    }

    /// 当前可用的原文件 URL：先新相对路径，再旧 previewPath 兼容
    /// （白名单目录外一律拒绝）。含文件系统检查，只在 task 里调用，
    /// 不在 body 渲染路径调用。
    static func resolvedURL(for attachment: AIAttachment) -> URL? {
        if let relative = attachment.storedRelativePath,
           let url = AIAttachmentDisplayLogic.resolvedURL(
               relativePath: relative, workspaceURL: workspaceURL),
           FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        if let previewPath = attachment.previewPath,
           let url = AIAttachmentDisplayLogic.allowedPreviewURL(
               path: previewPath, allowedRoots: allowedPreviewRoots),
           FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        return nil
    }

    /// 记录过原文件但现在不在了（缓存清理/临时文件被清/备份换机）。
    static func originalMissing(for attachment: AIAttachment,
                                category: AIAttachmentDisplayCategory,
                                hasResolvedURL: Bool) -> Bool {
        guard !hasResolvedURL else { return false }
        if attachment.storedRelativePath != nil { return true }
        if attachment.previewPath != nil,
           attachment.kind == .video || category == .audio {
            return true
        }
        return false
    }

    // MARK: 原文件生命周期清理（引用计数后删除）

    static func storedPaths(in attachments: [AIAttachment]) -> Set<String> {
        Set(attachments.compactMap(\.storedRelativePath))
    }

    static func storedPaths(
        in conversations: [AIConversation]) -> Set<String> {
        var paths: Set<String> = []
        for conversation in conversations {
            for message in conversation.messages {
                paths.formUnion(storedPaths(in: message.attachments))
            }
        }
        return paths
    }

    /// 删除候选原文件里已无现存引用的一批。retained 必须包含全部
    /// 现存会话与待发附件的引用（编辑回填与原消息共用同一路径，
    /// 还在用时绝不误删）。删除只限 Attachments/ 下的存储文件，
    /// 后台执行不卡界面。
    static func deleteUnreferencedStoredFiles(
        candidates: Set<String>, retainedPaths: Set<String>) {
        let orphans = AIAttachmentDisplayLogic.orphanedStoredPaths(
            candidates: candidates, retainedPaths: retainedPaths)
            .filter { $0.hasPrefix("Attachments/") }
        guard !orphans.isEmpty else { return }
        let workspace = workspaceURL
        Task.detached(priority: .utility) {
            for relativePath in orphans {
                guard let url = AIAttachmentDisplayLogic.resolvedURL(
                    relativePath: relativePath, workspaceURL: workspace)
                else { continue }
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    static func deleteUnreferencedStoredFiles(
        candidates: Set<String>,
        retainedConversations: [AIConversation],
        retainedAttachments: [AIAttachment] = []) {
        deleteUnreferencedStoredFiles(
            candidates: candidates,
            retainedPaths: storedPaths(in: retainedConversations)
                .union(storedPaths(in: retainedAttachments)))
    }
}

// MARK: - 图片解码缓存（降采样，后台解码，滚动不重复大解码）

enum AIAttachmentImageCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 64 * 1024 * 1024
        cache.countLimit = 120
        return cache
    }()

    private static func cacheKey(key: String, base64Count: Int,
                                 maxPixelSize: Int) -> NSString {
        "\(key)-\(maxPixelSize)-\(base64Count)" as NSString
    }

    /// 缓存命中同步取图：滚动回来直接显示，不闪占位。
    static func cachedImage(base64Count: Int, key: String,
                            maxPixelSize: Int) -> UIImage? {
        cache.object(forKey: cacheKey(key: key, base64Count: base64Count,
                                      maxPixelSize: maxPixelSize))
    }

    static func load(base64: String, key: String,
                     maxPixelSize: Int) async -> UIImage? {
        let cacheKey = self.cacheKey(key: key, base64Count: base64.count,
                                     maxPixelSize: maxPixelSize)
        if let cached = cache.object(forKey: cacheKey) { return cached }
        let image = await Task.detached(priority: .userInitiated) {
            decodeThumbnail(base64: base64, maxPixelSize: maxPixelSize)
        }.value
        if let image {
            let cost = Int(image.size.width * image.size.height) * 4
            cache.setObject(image, forKey: cacheKey, cost: max(cost, 1))
        }
        return image
    }

    private static func decodeThumbnail(base64: String,
                                        maxPixelSize: Int) -> UIImage? {
        guard let data = Data(base64Encoded: base64),
              let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }
        // 只走 ImageIO 降采样缩略图；失败换 IfAbsent 再试一次，
        // 绝不回退全尺寸 UIImage(data:) 大解码爆内存，失败占位。
        for always in [true, false] {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: always,
                kCGImageSourceCreateThumbnailFromImageIfAbsent: !always,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ]
            if let cgImage = CGImageSourceCreateThumbnailAtIndex(
                source, 0, options as CFDictionary) {
                return UIImage(cgImage: cgImage)
            }
        }
        return nil
    }
}

/// base64 图片直接显示：保宽高比，高度封顶；解码走缓存+后台。
struct AIAttachmentBase64ImageView: View {
    let base64: String
    let cacheKey: String
    var maxWidth: CGFloat = 272
    var maxHeight: CGFloat = 360
    /// 网格/帧条用固定框填充裁切；单图用保比完整显示。
    var fillSize: CGSize? = nil
    /// 降采样上限：消息内约 900 保性能，大图预览传约 2400。
    var maxPixelSize: Int? = nil

    @State private var image: UIImage?
    @State private var failed = false

    init(base64: String, cacheKey: String, maxWidth: CGFloat = 272,
         maxHeight: CGFloat = 360, fillSize: CGSize? = nil,
         maxPixelSize: Int? = nil) {
        self.base64 = base64
        self.cacheKey = cacheKey
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
        self.fillSize = fillSize
        self.maxPixelSize = maxPixelSize
        // 缓存命中同步显示，滚动回来不闪占位/不跳变。
        _image = State(initialValue: AIAttachmentImageCache.cachedImage(
            base64Count: base64.count, key: cacheKey,
            maxPixelSize: Self.effectiveMaxPixelSize(
                maxWidth: maxWidth, maxHeight: maxHeight,
                maxPixelSize: maxPixelSize)))
    }

    private static func effectiveMaxPixelSize(
        maxWidth: CGFloat, maxHeight: CGFloat,
        maxPixelSize: Int?) -> Int {
        if let maxPixelSize { return max(maxPixelSize, 1) }
        return max(Int(max(maxWidth, maxHeight) * 3), 360)
    }

    private var effectiveMaxPixelSize: Int {
        Self.effectiveMaxPixelSize(maxWidth: maxWidth,
                                   maxHeight: maxHeight,
                                   maxPixelSize: maxPixelSize)
    }

    var body: some View {
        Group {
            if let image {
                if let fillSize {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: fillSize.width, height: fillSize.height)
                        .clipped()
                } else {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: displaySize(for: image).width,
                               height: displaySize(for: image).height)
                }
            } else {
                placeholder
            }
        }
        .task(id: "\(cacheKey)-\(effectiveMaxPixelSize)") {
            if image != nil { return }
            let loaded = await AIAttachmentImageCache.load(
                base64: base64, key: cacheKey,
                maxPixelSize: effectiveMaxPixelSize)
            if Task.isCancelled { return }
            image = loaded
            failed = loaded == nil
        }
    }

    private func displaySize(for image: UIImage) -> CGSize {
        let width = max(image.size.width, 1)
        let height = max(image.size.height, 1)
        let scale = min(maxWidth / width, maxHeight / height)
        return CGSize(width: width * scale, height: height * scale)
    }

    private var placeholder: some View {
        let size = fillSize ?? CGSize(width: maxWidth,
                                      height: min(maxHeight, maxWidth * 0.75))
        return ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(GlassTheme.accent.opacity(0.10))
            if failed {
                Image(systemName: "photo")
                    .foregroundStyle(GlassTheme.readableSecondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(width: size.width, height: size.height)
    }
}

// MARK: - PDF 页图（异步渲染 + 缓存）

enum AIAttachmentPDFPageCache {
    private static let cache: NSCache<NSString, NSArray> = {
        let cache = NSCache<NSString, NSArray>()
        cache.totalCostLimit = 32 * 1024 * 1024
        cache.countLimit = 16
        return cache
    }()

    /// 缓存命中同步取页图，滚动回来不闪占位。
    static func cachedPages(url: URL, maxPages: Int = 4) -> [UIImage]? {
        cache.object(forKey: "\(url.path)-\(maxPages)" as NSString)
            as? [UIImage]
    }

    static func load(url: URL, maxPages: Int = 4) async -> [UIImage] {
        let key = "\(url.path)-\(maxPages)" as NSString
        if let cached = cache.object(forKey: key) as? [UIImage] {
            return cached
        }
        let images = await Task.detached(priority: .userInitiated) {
            renderPages(url: url, maxPages: maxPages)
        }.value
        if !images.isEmpty {
            let cost = images.reduce(0) {
                $0 + Int($1.size.width * $1.size.height) * 4
            }
            cache.setObject(images as NSArray, forKey: key, cost: max(cost, 1))
        }
        return images
    }

    private static func renderPages(url: URL, maxPages: Int) -> [UIImage] {
        guard let doc = PDFDocument(url: url), !doc.isLocked else { return [] }
        var images: [UIImage] = []
        for index in 0..<min(doc.pageCount, maxPages) {
            guard let page = doc.page(at: index) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            guard bounds.width > 0, bounds.height > 0 else { continue }
            let scale = 720 / max(bounds.width, bounds.height)
            let size = CGSize(width: bounds.width * scale,
                              height: bounds.height * scale)
            images.append(page.thumbnail(of: size, for: .mediaBox))
        }
        return images
    }
}

/// PDF 直接显示页图：扫描件用已保存帧图，新附件从原文件渲染前几页。
struct AIAttachmentPDFPagesView: View {
    let attachment: AIAttachment
    let url: URL?
    var language: AppLanguage
    var maxWidth: CGFloat = 252
    var maxHeight: CGFloat = 340

    @State private var renderedPages: [UIImage] = []
    @State private var renderFinished = false

    init(attachment: AIAttachment, url: URL?, language: AppLanguage,
         maxWidth: CGFloat = 252, maxHeight: CGFloat = 340) {
        self.attachment = attachment
        self.url = url
        self.language = language
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
        if attachment.frameBase64s.isEmpty, let url,
           let cached = AIAttachmentPDFPageCache.cachedPages(url: url) {
            _renderedPages = State(initialValue: cached)
            _renderFinished = State(initialValue: true)
        }
    }

    var body: some View {
        Group {
            if !attachment.frameBase64s.isEmpty {
                framePages
            } else if url != nil && !renderedPages.isEmpty {
                renderedPageStrip
            } else if url != nil && !renderFinished {
                placeholder
            } else if url != nil && renderFinished {
                // 渲染失败/为空明说，不留空白。
                Text(L10n.t("chat.attach.pdfRenderFailed", language))
                    .font(.caption)
                    .foregroundStyle(GlassTheme.readableSecondary)
            } else {
                EmptyView()
            }
        }
        .task(id: url?.path ?? "no-pdf-url") {
            guard attachment.frameBase64s.isEmpty, let url,
                  !renderFinished else { return }
            let pages = await AIAttachmentPDFPageCache.load(url: url)
            if Task.isCancelled { return }
            renderedPages = pages
            renderFinished = true
        }
    }

    private var framePages: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 8) {
                ForEach(Array(attachment.frameBase64s.enumerated()),
                        id: \.offset) { index, frame in
                    VStack(spacing: 4) {
                        AIAttachmentBase64ImageView(
                            base64: frame,
                            cacheKey: "\(attachment.id.uuidString)-pdf-\(index)",
                            maxWidth: pageWidth, maxHeight: maxHeight)
                            .clipShape(RoundedRectangle(cornerRadius: 12,
                                                        style: .continuous))
                        pageLabel(index)
                    }
                }
            }
        }
    }

    private var renderedPageStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 8) {
                ForEach(Array(renderedPages.enumerated()),
                        id: \.offset) { index, page in
                    VStack(spacing: 4) {
                        Image(uiImage: page)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: pageWidth, maxHeight: maxHeight)
                            .clipShape(RoundedRectangle(cornerRadius: 12,
                                                        style: .continuous))
                        pageLabel(index)
                    }
                }
            }
        }
    }

    private var pageWidth: CGFloat {
        let count = max(attachment.frameBase64s.count, renderedPages.count)
        return count > 1 ? maxWidth * 0.82 : maxWidth
    }

    private func pageLabel(_ index: Int) -> some View {
        Text(L10n.tf("chat.attach.page", language, index + 1))
            .font(.caption2)
            .foregroundStyle(GlassTheme.readableSecondary)
    }

    private var placeholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(GlassTheme.accent.opacity(0.08))
            ProgressView().controlSize(.small)
        }
        .frame(width: maxWidth, height: min(maxHeight, maxWidth * 1.2))
    }
}

// MARK: - 播放协调（全局单播放 + 播放音频会话）

/// 多个视频/音频只许一个出声：新播放开始时暂停其它全部；
/// 播放前切 AVAudioSession .playback，静音开关下也能听见。
@MainActor
final class AIAttachmentPlaybackCoordinator {
    static let shared = AIAttachmentPlaybackCoordinator()

    private var pauseHandlers: [UUID: @MainActor () -> Void] = [:]

    func register(id: UUID, pause: @escaping @MainActor () -> Void) {
        pauseHandlers[id] = pause
    }

    func unregister(id: UUID) {
        pauseHandlers[id] = nil
    }

    func activate(id: UUID) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
        for (otherID, pause) in pauseHandlers where otherID != id {
            pause()
        }
    }
}

// MARK: - 音频内嵌播放

@MainActor
final class AIAttachmentAudioController: ObservableObject {
    @Published var isPlaying = false
    @Published var currentSeconds: Double = 0
    @Published var durationSeconds: Double = 0
    @Published var failed = false

    private let playbackID = UUID()
    private var player: AVPlayer?
    private var observer: Any?
    private var statusCancellable: AnyCancellable?
    private var loadedPath: String?

    func setup(url: URL, fallbackDuration: Double?) {
        guard loadedPath != url.path else { return }
        stopAndRelease()
        failed = false
        loadedPath = url.path
        if let fallbackDuration, fallbackDuration > 0 {
            durationSeconds = fallbackDuration
        }
        let item = AVPlayerItem(url: url)
        let newPlayer = AVPlayer(playerItem: item)
        player = newPlayer
        AIAttachmentPlaybackCoordinator.shared.register(id: playbackID) {
            [weak self] in self?.pause()
        }
        statusCancellable = item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if status == .failed {
                        self.failed = true
                        self.isPlaying = false
                    } else if status == .readyToPlay {
                        self.failed = false
                    }
                }
            }
        observer = newPlayer.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                let seconds = CMTimeGetSeconds(time)
                if seconds.isFinite { self.currentSeconds = seconds }
                if let duration = self.player?.currentItem?.duration {
                    let total = CMTimeGetSeconds(duration)
                    if total.isFinite, total > 0 {
                        self.durationSeconds = total
                        if seconds >= total - 0.05 { self.isPlaying = false }
                    }
                }
            }
        }
        let controller = self
        Task {
            if let duration = try? await item.asset.load(.duration) {
                let total = CMTimeGetSeconds(duration)
                if total.isFinite, total > 0 {
                    await MainActor.run {
                        controller.durationSeconds = total
                    }
                }
            }
        }
    }

    func toggle() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
            return
        }
        if durationSeconds > 0, currentSeconds >= durationSeconds - 0.1 {
            player.seek(to: .zero)
            currentSeconds = 0
        }
        AIAttachmentPlaybackCoordinator.shared.activate(id: playbackID)
        player.play()
        isPlaying = true
    }

    func pause() {
        player?.pause()
        isPlaying = false
    }

    func stopAndRelease() {
        AIAttachmentPlaybackCoordinator.shared.unregister(id: playbackID)
        statusCancellable = nil
        if let observer, let player {
            player.removeTimeObserver(observer)
        }
        observer = nil
        player?.pause()
        player = nil
        loadedPath = nil
        isPlaying = false
        currentSeconds = 0
    }
}

struct AIAttachmentAudioPlayerView: View {
    let url: URL
    var fallbackDuration: Double?
    var language: AppLanguage

    @StateObject private var controller = AIAttachmentAudioController()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
        HStack(spacing: 10) {
            Button {
                controller.toggle()
            } label: {
                Image(systemName: controller.isPlaying
                      ? "pause.circle.fill" : "play.circle.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(GlassTheme.accent)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.t(controller.isPlaying
                                       ? "chat.attach.pause"
                                       : "chat.attach.play", language))
            VStack(alignment: .leading, spacing: 4) {
                progressBar
                HStack {
                    Text(AIAttachmentDisplayLogic.formattedDuration(
                        max(controller.currentSeconds, 0.1)) ?? "0:00")
                    Spacer()
                    Text(AIAttachmentDisplayLogic.formattedDuration(
                        controller.durationSeconds) ?? "--:--")
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(GlassTheme.readableSecondary)
            }
        }
        if controller.failed {
            Text(L10n.t("chat.attach.playbackFailed", language))
                .font(.caption)
                .foregroundStyle(GlassTheme.readableSecondary)
        }
        }
        .onAppear {
            controller.setup(url: url, fallbackDuration: fallbackDuration)
        }
        .onChange(of: url.path) { _, _ in
            controller.setup(url: url, fallbackDuration: fallbackDuration)
        }
        .onDisappear { controller.stopAndRelease() }
    }

    private var progressBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(GlassTheme.accent.opacity(0.16))
                Capsule().fill(GlassTheme.accent)
                    .frame(width: geo.size.width * progress)
            }
        }
        .frame(height: 5)
    }

    private var progress: CGFloat {
        guard controller.durationSeconds > 0 else { return 0 }
        return min(max(controller.currentSeconds
                       / controller.durationSeconds, 0), 1)
    }
}

// MARK: - AVPlayerLayer 直渲染

/// 播放器画面层直渲染：显式 frame 跟随布局，resizeAspect 保比例。
struct AIPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer

    final class PlayerLayerUIView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        // backing layer 由 UIKit 管理 frame：手动设为 bounds
        // 会移位（bounds 原点非零时）致画面偏移/黑屏，只设
        // player/gravity/背景，不碰 frame。
    }

    func makeUIView(context: Context) -> PlayerLayerUIView {
        let view = PlayerLayerUIView()
        view.backgroundColor = .black
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.backgroundColor = UIColor.black.cgColor
        return view
    }

    func updateUIView(_ uiView: PlayerLayerUIView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }
}

// MARK: - 视频内嵌播放 / 帧图降级

struct AIAttachmentVideoView: View {
    let attachment: AIAttachment
    let url: URL?
    var language: AppLanguage
    var maxWidth: CGFloat = 272
    var maxHeight: CGFloat = 360
    var compact = false
    /// 原文件 URL 还在后台解析：先显示封面，不误报已清理。
    var isResolvingURL = false

    @State private var player: AVPlayer?
    @State private var playerPath: String?
    @State private var aspectRatio: CGFloat = 16.0 / 9.0
    @State private var playbackFailed = false
    @State private var playbackID = UUID()
    @State private var statusCancellable: AnyCancellable?
    @State private var rateCancellable: AnyCancellable?
    @State private var isReady = false
    @State private var isPlaying = false
    @State private var currentSeconds: Double = 0
    @State private var timeObserver: Any?
    /// 播放器代次：teardown/切视频递增，旧 seek completion
    /// 凭代次作废，不串扰新视频撤海报。
    @State private var playerGeneration = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let url, !playbackFailed {
                playerView(url: url)
            } else if isResolvingURL, !playbackFailed {
                posterOrPlaceholder
                    .frame(width: maxWidth, height: playerHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 16,
                                                style: .continuous))
            } else {
                frameFallback(failed: playbackFailed)
            }
            if let transcript = attachment.transcript,
               !AIAttachmentLoader.isSensitiveAttachment(attachment),
               AIAttachmentDisplayLogic.hasNonWhitespace(transcript) {
                AIAttachmentTextBlock(
                    title: L10n.t("chat.attach.transcript", language),
                    text: transcript,
                    limit: AIAttachmentDisplayLogic.maxVisibleTextChars,
                    language: language,
                    lineLimit: compact ? 3 : 8)
            } else if !compact, let note = attachment.note,
                      AIAttachmentDisplayLogic.hasNonWhitespace(note) {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(GlassTheme.readableSecondary)
                    .textSelection(.enabled)
            }
        }
        .onDisappear {
            // 统一 teardown：观察者/订阅/协调注册全拆除，
            // 不只 pause 留 timeObserver 泄漏与崩溃风险；
            // 回到可见区 task 按路径重建播放器。
            teardownPlayer()
        }
        .onChange(of: url?.path) { _, newPath in
            // task(id:) 可能已先为新路径建好播放器，此时
            // playerPath 已是新路径，不 teardown 误杀新播放器。
            if playerPath != newPath {
                teardownPlayer()
            }
            playbackFailed = false
        }
    }

    private func playerView(url: URL) -> some View {
        ZStack(alignment: .bottom) {
            Color.black
            if let player {
                // AVPlayerLayer 直渲染：SwiftUI VideoPlayer 在懒加载
                // 滚动+玻璃层下出现过能播但画面黑，层直渲染绕开。
                AIPlayerLayerView(player: player)
            }
            // item 就绪前海报盖住黑底，就绪后撤海报露真实画面
            if AIAttachmentDisplayLogic.shouldShowVideoPoster(
                isReady: isReady,
                hasPoster: !attachment.frameBase64s.isEmpty) {
                posterOrPlaceholder
            }
            if !isPlaying {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(.white.opacity(0.92))
                    .shadow(radius: 6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            videoControlBar
        }
        .frame(width: maxWidth, height: playerHeight)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { togglePlayback() }
        .accessibilityLabel(L10n.t(isPlaying ? "chat.attach.pause"
                                             : "chat.attach.play", language))
        .task(id: url.path) {
            if playerPath != url.path {
                teardownPlayer()
                playbackFailed = false
                isReady = false
                currentSeconds = 0
                let item = AVPlayerItem(url: url)
                // HDR/杜比视界等高动态源在小窗按 SDR 呈现，避免黑画面
                item.preferredForwardBufferDuration = 2
                let newPlayer = AVPlayer(playerItem: item)
                newPlayer.actionAtItemEnd = .pause
                player = newPlayer
                playerPath = url.path
                let generation = playerGeneration
                let id = playbackID
                AIAttachmentPlaybackCoordinator.shared.register(id: id) {
                    [weak newPlayer] in newPlayer?.pause()
                }
                statusCancellable = item.publisher(for: \.status)
                    .receive(on: DispatchQueue.main)
                    .sink { status in
                        MainActor.assumeIsolated {
                            if status == .failed {
                                newPlayer.pause()
                                playbackFailed = true
                            } else if status == .readyToPlay {
                                if AIAttachmentDisplayLogic
                                    .shouldSeekForPoster(
                                        isReady: isReady,
                                        isPlaying: isPlaying,
                                        currentSeconds: currentSeconds) {
                                    // 先定位到首帧附近让画面层出图，
                                    // seek 成功且代次/播放器未变才
                                    // 撤海报；失败保留海报不露黑屏，
                                    // 已播放不拉回开头。
                                    newPlayer.seek(
                                        to: CMTime(seconds: 0.05,
                                                   preferredTimescale: 600),
                                        toleranceBefore: .zero,
                                        toleranceAfter: .zero) { finished in
                                        Task { @MainActor in
                                            if AIAttachmentDisplayLogic
                                                .shouldRevealPoster(
                                                    seekFinished: finished,
                                                    generationMatches:
                                                        generation
                                                        == playerGeneration,
                                                    samePlayer:
                                                        player === newPlayer) {
                                                isReady = true
                                            }
                                        }
                                    }
                                } else if !isReady {
                                    isReady = true
                                }
                            }
                        }
                    }
                rateCancellable = newPlayer.publisher(
                    for: \.timeControlStatus)
                    .receive(on: DispatchQueue.main)
                    .sink { status in
                        MainActor.assumeIsolated {
                            isPlaying = status == .playing
                                || status == .waitingToPlayAtSpecifiedRate
                            if isPlaying {
                                AIAttachmentPlaybackCoordinator.shared
                                    .activate(id: id)
                            }
                        }
                    }
                timeObserver = newPlayer.addPeriodicTimeObserver(
                    forInterval: CMTime(seconds: 0.25,
                                        preferredTimescale: 600),
                    queue: .main) { time in
                    MainActor.assumeIsolated {
                        let seconds = CMTimeGetSeconds(time)
                        if seconds.isFinite { currentSeconds = seconds }
                    }
                }
            } else if let player {
                let id = playbackID
                AIAttachmentPlaybackCoordinator.shared.register(id: id) {
                    [weak player] in player?.pause()
                }
            }
            await loadAspectRatio(url: url)
        }
    }

    private var videoControlBar: some View {
        HStack(spacing: 8) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.caption.bold())
                .foregroundStyle(.white)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.35))
                    Capsule().fill(Color.white)
                        .frame(width: geo.size.width
                               * AIAttachmentDisplayLogic.videoProgress(
                                   currentSeconds: currentSeconds,
                                   durationSeconds:
                                       attachment.durationSeconds ?? 0))
                }
            }
            .frame(height: 4)
            Text("\(AIAttachmentDisplayLogic.formattedDuration(max(currentSeconds, 0.1)) ?? "0:00") / \(AIAttachmentDisplayLogic.formattedDuration(attachment.durationSeconds) ?? "--:--")")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.45))
    }

    private func togglePlayback() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
            return
        }
        let duration = attachment.durationSeconds ?? 0
        if duration > 0, currentSeconds >= duration - 0.1 {
            player.seek(to: .zero)
            currentSeconds = 0
        }
        AIAttachmentPlaybackCoordinator.shared.activate(id: playbackID)
        player.play()
        isPlaying = true
    }

    /// 统一 teardown：切视频/离屏/路径变化都走这里——
    /// 代次递增作废旧 seek completion，timeObserver 在
    /// 释放播放器前拆除，订阅与协调注册一并注销，
    /// 播放器引用释放防解码器泄漏。
    private func teardownPlayer() {
        playerGeneration += 1
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        player?.pause()
        statusCancellable = nil
        rateCancellable = nil
        AIAttachmentPlaybackCoordinator.shared.unregister(id: playbackID)
        player = nil
        playerPath = nil
        isReady = false
        isPlaying = false
        currentSeconds = 0
    }

    private var playerHeight: CGFloat {
        min(maxHeight, maxWidth / max(aspectRatio, 0.2))
    }

    private func loadAspectRatio(url: URL) async {
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.loadTracks(withMediaType: .video),
              let track = tracks.first,
              let size = try? await track.load(.naturalSize),
              let transform = try? await track.load(.preferredTransform)
        else { return }
        let transformed = size.applying(transform)
        let width = abs(transformed.width)
        let height = abs(transformed.height)
        guard width > 0, height > 0 else { return }
        await MainActor.run {
            aspectRatio = min(max(width / height, 0.45), 2.2)
        }
    }

    @ViewBuilder
    private var posterOrPlaceholder: some View {
        if let first = attachment.frameBase64s.first {
            AIAttachmentBase64ImageView(
                base64: first,
                cacheKey: "\(attachment.id.uuidString)-video-poster",
                maxWidth: maxWidth, maxHeight: maxHeight,
                fillSize: CGSize(width: maxWidth, height: playerHeight))
        } else {
            ZStack {
                Color.black.opacity(0.85)
                ProgressView().tint(.white)
            }
        }
    }

    @ViewBuilder
    private func frameFallback(failed: Bool) -> some View {
        if let first = attachment.frameBase64s.first {
            VStack(alignment: .leading, spacing: 6) {
                AIAttachmentBase64ImageView(
                    base64: first,
                    cacheKey: "\(attachment.id.uuidString)-video-frame-0",
                    maxWidth: maxWidth, maxHeight: maxHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 16,
                                                style: .continuous))
                if attachment.frameBase64s.count > 1 {
                    frameStrip
                }
                Text(L10n.t(failed ? "chat.attach.playbackFailed"
                             : "chat.attach.originalCleared", language))
                    .font(.caption)
                    .foregroundStyle(GlassTheme.readableSecondary)
            }
        } else {
            Text(L10n.t(failed ? "chat.attach.playbackFailed"
                         : "chat.attach.originalCleared", language))
                .font(.caption)
                .foregroundStyle(GlassTheme.readableSecondary)
        }
    }

    private var frameStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(attachment.frameBase64s.enumerated()),
                        id: \.offset) { index, frame in
                    AIAttachmentBase64ImageView(
                        base64: frame,
                        cacheKey: "\(attachment.id.uuidString)-video-frame-\(index)",
                        maxWidth: 92, maxHeight: 64,
                        fillSize: CGSize(width: 92, height: 64))
                        .clipShape(RoundedRectangle(cornerRadius: 8,
                                                    style: .continuous))
                }
            }
        }
        .frame(width: maxWidth, alignment: .leading)
    }
}

// MARK: - 文件正文 / 卡片

/// 直接显示的正文块：限量渲染，截断明说，可选中复制。
struct AIAttachmentTextBlock: View {
    var title: String? = nil
    let text: String
    var limit: Int = AIAttachmentDisplayLogic.maxVisibleTextChars
    var language: AppLanguage
    var lineLimit: Int? = nil
    private let visible: AIAttachmentVisibleText

    init(title: String? = nil, text: String,
         limit: Int = AIAttachmentDisplayLogic.maxVisibleTextChars,
         language: AppLanguage, lineLimit: Int? = nil) {
        self.title = title
        self.text = text
        self.limit = limit
        self.language = language
        self.lineLimit = lineLimit
        self.visible = AIAttachmentDisplayLogic.visibleText(text, limit: limit)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title {
                Text(title)
                    .font(.caption.bold())
                    .foregroundStyle(GlassTheme.readableSecondary)
            }
            Text(visible.text)
                .font(.footnote)
                .foregroundStyle(GlassTheme.readablePrimary)
                .lineLimit(lineLimit)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if visible.truncated {
                Text(L10n.tf("chat.attach.displayTruncated", language, limit))
                    .font(.caption2)
                    .foregroundStyle(GlassTheme.readableSecondary)
            }
        }
    }
}

struct AIAttachmentHeaderView: View {
    let attachment: AIAttachment
    let category: AIAttachmentDisplayCategory
    var language: AppLanguage

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: iconName)
                .font(.title3)
                .foregroundStyle(GlassTheme.accent)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(attachment.name)
                    .font(.footnote.bold())
                    .foregroundStyle(GlassTheme.readablePrimary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                if let detail = detailText {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(GlassTheme.readableSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var iconName: String {
        switch category {
        case .image: return "photo"
        case .video: return "film"
        case .pdf: return "doc.richtext"
        case .audio: return "waveform"
        case .text: return "doc.text"
        case .unrecognized: return "doc"
        }
    }

    private var detailText: String? {
        var parts: [String] = []
        let ext = (attachment.name as NSString).pathExtension.uppercased()
        if !ext.isEmpty { parts.append(ext) }
        if let size = AIAttachmentDisplayLogic.formattedByteCount(
            attachment.byteCount) {
            parts.append(size)
        }
        if let duration = AIAttachmentDisplayLogic.formattedDuration(
            attachment.durationSeconds) {
            parts.append(duration)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// 单个附件直接显示（消息内与待发区共用，compact 只缩小尺寸）。
struct AIAttachmentDirectView: View {
    let attachment: AIAttachment
    var language: AppLanguage
    var compact = false
    var onPreview: (() -> Void)? = nil

    /// category 只算一次缓存；resolvedURL 含文件系统检查，
    /// 在 task 后台算一次缓存，body 不做 IO、不重复算 category。
    @State private var category: AIAttachmentDisplayCategory
    @State private var categoryForKey: String
    @State private var resolvedURL: URL?
    @State private var resolvedForKey: String?

    init(attachment: AIAttachment, language: AppLanguage,
         compact: Bool = false, onPreview: (() -> Void)? = nil) {
        self.attachment = attachment
        self.language = language
        self.compact = compact
        self.onPreview = onPreview
        _category = State(initialValue:
            AIAttachmentDisplayLogic.category(for: attachment))
        _categoryForKey = State(initialValue: Self.key(for: attachment))
    }

    private static func key(for attachment: AIAttachment) -> String {
        [attachment.id.uuidString, attachment.kind.rawValue,
         attachment.name, attachment.mimeType,
         attachment.storedRelativePath ?? "",
         attachment.previewPath ?? ""].joined(separator: "|")
    }

    private var attachmentKey: String { Self.key(for: attachment) }

    var body: some View {
        Group {
            switch category {
            case .image:
                imageView
            case .video:
                card {
                    VStack(alignment: .leading, spacing: 8) {
                        AIAttachmentHeaderView(attachment: attachment,
                                               category: category,
                                               language: language)
                        AIAttachmentVideoView(
                            attachment: attachment,
                            url: resolvedURL,
                            language: language,
                            maxWidth: contentWidth,
                            maxHeight: compact ? 150 : 360,
                            compact: compact,
                            isResolvingURL: resolvedForKey != attachmentKey)
                    }
                }
            case .pdf, .audio, .text, .unrecognized:
                card { fileContent }
            }
        }
        .task(id: attachmentKey) {
            let key = attachmentKey
            if categoryForKey != key {
                category = AIAttachmentDisplayLogic.category(for: attachment)
                categoryForKey = key
            }
            guard resolvedForKey != key else { return }
            let att = attachment
            let url = await Task.detached(priority: .userInitiated) {
                AIAttachmentFileStore.resolvedURL(for: att)
            }.value
            if Task.isCancelled { return }
            resolvedURL = url
            resolvedForKey = key
        }
    }

    /// 消息可用宽度内的大卡：小屏自动收窄，不溢出头像与页边距。
    static var messageWidth: CGFloat {
        min(272, max(220, UIScreen.main.bounds.width - 114))
    }

    private var cardWidth: CGFloat {
        compact ? 248 : Self.messageWidth
    }
    private var contentWidth: CGFloat { cardWidth - 20 }

    private func card<Content: View>(
        @ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(10)
            .frame(width: cardWidth, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(GlassTheme.accent.opacity(0.10)))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(GlassTheme.accent.opacity(0.20), lineWidth: 1))
    }

    @ViewBuilder
    private var imageView: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Button {
                onPreview?()
            } label: {
                if let base64 = attachment.base64 {
                    AIAttachmentBase64ImageView(
                        base64: base64,
                        cacheKey: "\(attachment.id.uuidString)-image",
                        maxWidth: compact ? 156 : Self.messageWidth,
                        maxHeight: compact ? 118 : 360,
                        fillSize: compact
                            ? CGSize(width: 156, height: 118) : nil,
                        maxPixelSize: compact ? 468 : 900)
                        .clipShape(RoundedRectangle(cornerRadius: 16,
                                                    style: .continuous))
                } else {
                    Text(L10n.t("chat.attach.previewUnavailable", language))
                        .font(.caption)
                        .foregroundStyle(GlassTheme.readableSecondary)
                        .frame(width: compact ? 156 : Self.messageWidth,
                               height: compact ? 118 : 180)
                        .background(
                            RoundedRectangle(cornerRadius: 16,
                                             style: .continuous)
                                .fill(GlassTheme.accent.opacity(0.10)))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(attachment.name)
            Text(captionText)
                .font(.caption2)
                .foregroundStyle(GlassTheme.readableSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: compact ? 156 : Self.messageWidth,
                       alignment: .trailing)
        }
    }

    private var captionText: String {
        if let size = AIAttachmentDisplayLogic.formattedByteCount(
            attachment.byteCount) {
            return "\(attachment.name) · \(size)"
        }
        return attachment.name
    }

    @ViewBuilder
    private var fileContent: some View {
        let url = resolvedURL
        VStack(alignment: .leading, spacing: 8) {
            AIAttachmentHeaderView(attachment: attachment,
                                   category: category, language: language)
            if (category == .pdf || category == .audio),
               resolvedForKey != attachmentKey,
               attachment.storedRelativePath != nil
                || attachment.previewPath != nil {
                ProgressView().controlSize(.small)
            }
            if category == .pdf {
                AIAttachmentPDFPagesView(
                    attachment: attachment, url: url, language: language,
                    maxWidth: contentWidth,
                    maxHeight: compact ? 170 : 340)
            }
            if category == .audio {
                if let url {
                    AIAttachmentAudioPlayerView(
                        url: url,
                        fallbackDuration: attachment.durationSeconds,
                        language: language)
                } else if resolvedForKey == attachmentKey,
                          AIAttachmentFileStore.originalMissing(
                    for: attachment, category: category,
                    hasResolvedURL: url != nil) {
                    clearedNote
                }
                if let transcript = attachment.transcript,
                   !AIAttachmentLoader.isSensitiveAttachment(attachment),
                   AIAttachmentDisplayLogic.hasNonWhitespace(transcript) {
                    AIAttachmentTextBlock(
                        title: L10n.t("chat.attach.transcript", language),
                        text: transcript,
                        limit: AIAttachmentDisplayLogic.maxVisibleTextChars,
                        language: language,
                        lineLimit: compact ? 4 : 8)
                }
            }
            if let text = attachment.textContent,
               !AIAttachmentLoader.isSensitiveAttachment(attachment),
               AIAttachmentDisplayLogic.hasNonWhitespace(text),
               !(compact && category == .pdf
                 && (url != nil || !attachment.frameBase64s.isEmpty)) {
                AIAttachmentTextBlock(
                    title: category == .pdf
                        ? L10n.t("chat.attach.extractedText", language) : nil,
                    text: text,
                    limit: AIAttachmentDisplayLogic.maxVisibleTextChars,
                    language: language,
                    lineLimit: compact ? 6 : 8)
            }
            if category == .pdf, url == nil,
               resolvedForKey == attachmentKey,
               attachment.frameBase64s.isEmpty,
               AIAttachmentFileStore.originalMissing(
                   for: attachment, category: category,
                   hasResolvedURL: false) {
                clearedNote
            }
            if let note = attachment.note,
               AIAttachmentDisplayLogic.hasNonWhitespace(note),
               // PDF 总页数 note 直接显示时始终可见（含待发区）。
               category == .pdf || category == .unrecognized || !compact
                || !AIAttachmentDisplayLogic.hasNonWhitespace(
                    attachment.textContent)
                    && !AIAttachmentDisplayLogic.hasNonWhitespace(
                        attachment.transcript) {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(GlassTheme.readableSecondary)
                    .textSelection(.enabled)
            } else if AIAttachmentLoader.isSensitiveAttachment(attachment) {
                // 旧历史敏感附件无 note：只显拦截说明，不直显内容。
                Text("已按已知敏感标记拦截：内容不显示、不发送给 AI。")
                    .font(.caption)
                    .foregroundStyle(GlassTheme.readableSecondary)
                    .textSelection(.enabled)
            }
        }
    }

    private var clearedNote: some View {
        Text(L10n.t("chat.attach.originalCleared", language))
            .font(.caption)
            .foregroundStyle(GlassTheme.readableSecondary)
    }
}

// MARK: - 消息内附件组（多图网格，其余纵向直接显示）

struct AIAttachmentMessageView: View {
    let attachments: [AIAttachment]
    var language: AppLanguage
    var onPreview: (AIAttachment) -> Void

    var body: some View {
        if attachments.count > 1,
           attachments.allSatisfy({ $0.kind == .image
               && !AIAttachmentLoader.isSensitiveAttachment($0) }) {
            imageGrid
        } else {
            VStack(alignment: .trailing, spacing: 8) {
                ForEach(attachments) { attachment in
                    AIAttachmentDirectView(
                        attachment: attachment, language: language,
                        onPreview: { onPreview(attachment) })
                }
            }
        }
    }

    private var imageGrid: some View {
        let cell = (AIAttachmentDirectView.messageWidth - 6) / 2
        return LazyVGrid(columns: [GridItem(.fixed(cell), spacing: 6),
                                   GridItem(.fixed(cell), spacing: 6)],
                         alignment: .trailing, spacing: 6) {
            ForEach(attachments) { attachment in
                Button {
                    onPreview(attachment)
                } label: {
                    if let base64 = attachment.base64 {
                        AIAttachmentBase64ImageView(
                            base64: base64,
                            cacheKey: "\(attachment.id.uuidString)-grid",
                            maxWidth: cell, maxHeight: cell,
                            fillSize: CGSize(width: cell, height: cell))
                            .clipShape(RoundedRectangle(cornerRadius: 14,
                                                        style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: 14,
                                         style: .continuous)
                            .fill(GlassTheme.accent.opacity(0.10))
                            .frame(width: cell, height: cell)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(attachment.name)
            }
        }
        .frame(width: AIAttachmentDirectView.messageWidth,
               alignment: .trailing)
    }
}

// MARK: - 待发区附件（直接可见 + 删除）

struct AIAttachmentComposerView: View {
    let attachment: AIAttachment
    var language: AppLanguage
    var onPreview: () -> Void
    var onRemove: () -> Void

    var body: some View {
        AIAttachmentDirectView(attachment: attachment, language: language,
                               compact: true, onPreview: onPreview)
            .overlay(alignment: .topTrailing) {
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(GlassTheme.readableSecondary)
                        .background(Circle().fill(Color.white.opacity(0.85)))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.t("chat.attach.remove", language))
            }
    }
}

import Foundation
import UIKit
import AVFoundation
import Speech
import PDFKit
import Compression

// MARK: - 附件真实内容提取（视频抽帧/转写、PDF、Office、zip、音频）
//
// 原则：能识别的内容真实随消息发给模型（帧图走视觉通道、文本走
// textContent/transcript）；识别不了的明确写明无法识别及原因，
// 不写占位冒充已发送。同步解析在后台任务执行，不阻塞主线程；
// 单文件/数量/总量都有上限，解析边抽边截断，防大文件 OOM。

/// 附件上限（互审 P1）：超限明确报错，不整份硬扛进内存。
enum AIAttachmentLimits {
    /// 普通文件单文件上限（解析需整份读入）
    static let maxFileBytes = 50_000_000
    /// 视频单文件上限（只抽帧/导出音频，不整份解析）
    static let maxVideoBytes = 200_000_000
    /// 一条消息最多附件数
    static let maxAttachmentsPerMessage = 10
    /// 一条消息全部视觉图 base64 字符总量上限（约 9MB 图片数据）
    static let maxVisualBase64Chars = 12_000_000
    /// 注入文本上限
    static let maxTextChars = 60_000
    /// 转写文本上限
    static let maxTranscriptChars = 20_000
    /// zip 条目数上限：大部头 EPUB 小说章节+图片可达数千条，
    /// 2000 会整本判失败；20000 仍防异常目录撑爆内存
    /// （每条目仅目录元数据，正文抽取另有上限）。
    static let maxZipEntries = 20_000
    /// EPUB 累计扫描解压上限：只扫 spine 章节、逐章释放。
    /// 正文上限仅 60k 字符，25MB 扫描已足够覆盖大书前部
    /// 章节；稀疏大书逐章解压+正则总输入被此上限钳住，
    /// 不数十秒阻塞发送。触发只跳过超限单章、继续后续
    /// 小章，已抽部分发送并在 note 明说。
    static let maxEPUBScannedBytes = 25_000_000
    /// zip/Office 累计解压抽取上限
    static let maxExtractedBytes = 5_000_000

    static func exceedsLimit(size: Int, limit: Int) -> Bool { size > limit }

    /// 追加附件前检查数量与视觉图总量；超限返回 false 由 UI 提示。
    static func canAppend(existing: [AIAttachment], new: AIAttachment) -> Bool {
        guard existing.count < maxAttachmentsPerMessage else { return false }
        let total = existing.reduce(0) { $0 + $1.visualBase64Chars }
            + new.visualBase64Chars
        return total <= maxVisualBase64Chars
    }
}

/// 附件异步解析状态纯逻辑（可单测）：选文件先占位上屏，
/// 解析在后台进行，发送不被解析阻塞；发送请求组装前
/// 必须等解析完成并把结果写回同一附件（id 不变），
/// 解析失败明说原因，绝不把未解析占位当已发送内容。
enum AIAttachmentParseLogic {
    static let parsingNote =
        "附件解析中：内容尚未发送，解析完成后随本条消息发送。"
    static let interruptedNote =
        "附件解析中断（App 退出或被终止）：内容未发送给 AI；请重新添加附件发送。"

    /// 选文件即生成的占位附件：只有文件名/大小与解析中
    /// 说明，无任何内容字段，卡片 note 显示解析中。
    static func placeholder(name: String,
                            byteCount: Int?) -> AIAttachment {
        AIAttachment(kind: .file, name: name, note: parsingNote,
                     byteCount: byteCount, parseState: .parsing)
    }

    /// 解析完成写回：保留占位 id（消息/待发区原地更新），
    /// 清解析状态。视觉图总量超上限时去掉图片并在 note
    /// 明说图片未发送，文本/转写/说明照常发送——占位时
    /// 视觉量未知，追加检查拦不住，完成时必须兜底。
    static func completed(_ parsed: AIAttachment,
                          placeholderID: UUID,
                          otherVisualBase64Chars: Int)
        -> AIAttachment {
        var result = parsed
        result.id = placeholderID
        result.parseState = nil
        if otherVisualBase64Chars + result.visualBase64Chars
            > AIAttachmentLimits.maxVisualBase64Chars {
            result.base64 = nil
            result.frameBase64s = []
            let limitNote = "图片总量超过上限，图片未发送给 AI（文本与说明照常发送）。"
            result.note = result.note.map { $0 + limitNote }
                ?? limitNote
        }
        return result
    }

    /// 解析失败写回：保留占位身份与大小，清全部内容字段，
    /// note 明说失败原因与内容未发送，不假装已识别。
    static func failed(placeholder: AIAttachment,
                       reason: String) -> AIAttachment {
        AIAttachment(
            id: placeholder.id, kind: placeholder.kind,
            name: placeholder.name,
            mimeType: placeholder.mimeType,
            note: "附件解析失败：\(reason)。内容未发送给 AI；可换个文件或转成 PDF、文本、图片后重发。",
            byteCount: placeholder.byteCount,
            parseState: .failed)
    }

    /// 请求组装时解析中附件的明示行：正常流程请求会等
    /// 解析完成走不到这里；历史/中断残留解析中附件组装
    /// 时只发这一行明说未发送，不发占位 note 冒充内容。
    static func modelNote(for attachment: AIAttachment) -> String? {
        guard attachment.parseState == .parsing else { return nil }
        return "[附件 \(attachment.name)：解析未完成，内容未发送]"
    }

    /// 一组附件里仍在解析的 id（发送时收集对应解析任务）。
    static func pendingIDs(in attachments: [AIAttachment]) -> [UUID] {
        attachments.filter { $0.parseState == .parsing }.map(\.id)
    }
}

enum AIAttachmentContentError: LocalizedError {
    case videoFramesFailed(String)
    case fileUnreadable(String)
    case fileTooLarge(String, Int, Int)
    case parseTimedOut(Int)

    var errorDescription: String? {
        switch self {
        case .videoFramesFailed(let name):
            return L10n.cf("chat.attach.videoFailed", name)
        case .fileUnreadable(let name):
            return L10n.cf("chat.attach.fileFailed", name)
        case .fileTooLarge(let name, let size, let limit):
            return L10n.cf("chat.attach.tooLarge", name,
                           size / 1_000_000, limit / 1_000_000)
        case .parseTimedOut(let seconds):
            return "附件解析超时（超过 \(seconds) 秒）：内容未发送给 AI；请重新添加附件发送。"
        }
    }
}

/// 转写结果：失败带准确原因，note 文案与实际状态一致。
struct AITranscriptionResult {
    var text: String?
    var failureReason: String?
}

extension AIAttachmentLoader {

    // MARK: 视频

    /// 按时长决定抽帧数：短视频 4 帧，长视频最多 12 帧。
    static func videoFrameCount(durationSeconds: Double) -> Int {
        switch durationSeconds {
        case ..<5: return 4
        case ..<15: return 6
        case ..<30: return 8
        case ..<60: return 10
        default: return 12
        }
    }

    /// 选视频后真实处理：抽关键帧（视觉图片发送）+ 音轨本机转写。
    /// 抽帧失败直接抛错由 UI 提示，不生成占位附件。
    static func videoAttachment(url: URL, name: String,
                                previewPath: String?,
                                storedRelativePath: String? = nil,
                                byteCount: Int? = nil) async throws -> AIAttachment {
        if let size = fileSize(at: url),
           AIAttachmentLimits.exceedsLimit(
               size: size, limit: AIAttachmentLimits.maxVideoBytes) {
            throw AIAttachmentContentError.fileTooLarge(
                name, size, AIAttachmentLimits.maxVideoBytes)
        }
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        let seconds = CMTimeGetSeconds(duration)
        guard seconds.isFinite, seconds > 0 else {
            throw AIAttachmentContentError.videoFramesFailed(name)
        }
        let frameCount = videoFrameCount(durationSeconds: seconds)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 1024, height: 1024)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)

        var frames: [String] = []
        var framesChars = 0
        for index in 0..<frameCount {
            try Task.checkCancellation()
            // 均匀采样，避开首尾黑帧：5% … 95%
            let fraction = frameCount == 1 ? 0.5
                : 0.05 + 0.9 * Double(index) / Double(frameCount - 1)
            let time = CMTime(seconds: seconds * fraction, preferredTimescale: 600)
            if let cgImage = try? await generator.image(at: time).image,
               let data = UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.75) {
                let encoded = data.base64EncodedString()
                // 帧图总量封顶：超限的帧不再追加，note 里如实写实际帧数
                guard framesChars + encoded.count
                        <= AIAttachmentLimits.maxVisualBase64Chars else { break }
                frames.append(encoded)
                framesChars += encoded.count
            }
        }
        guard !frames.isEmpty else {
            throw AIAttachmentContentError.videoFramesFailed(name)
        }

        var transcript: String?
        var audioNote = "无音轨"
        let audioTracks = try? await asset.loadTracks(withMediaType: .audio)
        if let audioTracks, !audioTracks.isEmpty {
            if let audioURL = await exportAudio(asset: asset) {
                let result = await transcribeAudio(url: audioURL)
                try? FileManager.default.removeItem(at: audioURL)
                transcript = result.text
                audioNote = transcript == nil
                    ? "有音轨但未转写（\(result.failureReason ?? "转写失败")），未发送转写文本"
                    : "音频已在本机转写（中文 zh-CN），文本随消息发送"
            } else {
                audioNote = "有音轨但音频导出失败或超时，未发送转写文本"
            }
        }
        let note = String(format: "视频时长 %.1f 秒，已抽取 %d 帧关键帧图片随消息发送（按时间顺序）；%@。",
                          seconds, frames.count, audioNote)
        // 原视频存 AIWorkspace 唯一名供消息内直接播放；相册临时文件
        // 不再作为长期预览路径。存储失败才保留旧 previewPath 兜底。
        var storedPath = storedRelativePath
        var storedBytes = byteCount ?? fileSize(at: url)
        if storedPath == nil,
           let stored = await Task.detached(priority: .userInitiated, operation: {
               AIAttachmentFileStore.storeCopy(from: url, originalName: name)
           }).value {
            storedPath = stored.relativePath
            storedBytes = stored.byteCount ?? storedBytes
        }
        return AIAttachment(kind: .video, name: name, mimeType: "video/quicktime",
                            note: note,
                            previewPath: storedPath == nil ? previewPath : nil,
                            frameBase64s: frames, transcript: transcript,
                            durationSeconds: seconds,
                            storedRelativePath: storedPath,
                            byteCount: storedBytes)
    }

    /// 音频导出带 60 秒超时，超时取消导出不无限等。
    private static func exportAudio(asset: AVAsset) async -> URL? {
        guard let session = AVAssetExportSession(
            asset: asset, presetName: AVAssetExportPresetAppleM4A) else { return nil }
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("forgessh-audio-\(UUID().uuidString).m4a")
        session.outputURL = out
        session.outputFileType = .m4a
        let ok = await withCheckedContinuation { continuation in
            let gate = ResumeOnceGate<Bool>()
            session.exportAsynchronously {
                gate.resume(continuation, returning: session.status == .completed)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 60) {
                session.cancelExport()
                gate.resume(continuation, returning: false)
            }
        }
        if ok { return out }
        try? FileManager.default.removeItem(at: out)
        return nil
    }

    // MARK: 音频转写（Speech 真本机，zh-CN）

    /// 只走本机识别：设备不支持 on-device 时明说未转写，
    /// 绝不悄悄把音频发到 Apple 服务器还写「本机转写」。
    static func transcribeAudio(url: URL) async -> AITranscriptionResult {
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard status == .authorized else {
            return AITranscriptionResult(text: nil, failureReason: "语音识别未授权")
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
              recognizer.isAvailable else {
            return AITranscriptionResult(text: nil, failureReason: "中文语音识别不可用")
        }
        guard recognizer.supportsOnDeviceRecognition else {
            return AITranscriptionResult(
                text: nil, failureReason: "此设备不支持本机转写，为避免音频外发已跳过")
        }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.requiresOnDeviceRecognition = true
        let taskBox = RecognitionTaskBox()
        let result: AITranscriptionResult = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let gate = ResumeOnceGate<AITranscriptionResult>()
                let task = recognizer.recognitionTask(with: request) { result, error in
                    if let result, result.isFinal {
                        let text = result.bestTranscription.formattedString
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        gate.resume(continuation, returning: AITranscriptionResult(
                            text: text.isEmpty ? nil : cappedTranscript(text),
                            failureReason: text.isEmpty ? "未识别到语音内容" : nil))
                    } else if let error {
                        let nsError = error as NSError
                        gate.resume(continuation, returning: AITranscriptionResult(
                            text: nil,
                            failureReason: transcriptionFailureReason(
                                domain: nsError.domain, code: nsError.code)))
                    }
                }
                taskBox.task = task
                // 超时兜底：长音频转写不无限等
                DispatchQueue.global().asyncAfter(deadline: .now() + 120) {
                    task.cancel()
                    gate.resume(continuation, returning: AITranscriptionResult(
                        text: nil, failureReason: "本机转写超时"))
                }
            }
        } onCancel: {
            taskBox.task?.cancel()
        }
        return result
    }

    /// 转写失败原因分类：无语音与其它错误分开写，不笼统报失败。
    static func transcriptionFailureReason(domain: String, code: Int) -> String {
        // AssistantErrorDomain 1110：未检测到语音（纯音乐/环境声常见）
        if code == 1110 { return "未识别到语音内容" }
        return "本机转写失败（\(domain) \(code)）"
    }

    static func cappedTranscript(_ text: String) -> String {
        guard text.count > AIAttachmentLimits.maxTranscriptChars else { return text }
        return String(text.prefix(AIAttachmentLimits.maxTranscriptChars))
            + "\n[转写文本已截断，只发送前 \(AIAttachmentLimits.maxTranscriptChars) 字]"
    }

    // MARK: 文件（异步真实识别）

    /// 文件附件异步入口：图片/PDF/Office/zip/音频/视频/文本都抽真实内容；
    /// 无法识别的二进制在 note 里明说无法识别，不冒充已发送。
    /// 同步解析（读文件/PDF/Office/zip/文本）在后台任务执行。
    static func fileAttachmentAsync(url: URL) async throws -> AIAttachment {
        let name = url.lastPathComponent
        let ext = url.pathExtension.lowercased()
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        // 先查大小再读入：超限明确报错，不整份硬扛进内存
        let limit = ["mp4", "mov", "m4v"].contains(ext)
            ? AIAttachmentLimits.maxVideoBytes : AIAttachmentLimits.maxFileBytes
        if let size = fileSize(at: url),
           AIAttachmentLimits.exceedsLimit(size: size, limit: limit) {
            throw AIAttachmentContentError.fileTooLarge(name, size, limit)
        }

        // 敏感文件名先于视频/音频处理拦截：不抽帧、不转写、
        // 不生成视觉内容（此前只拦 parseFileAttachment，
        // 敏感视频/音频仍抽帧转写并直显发送）。
        if isSensitiveAttachmentName(name) {
            let stored = await storeOriginalCopy(url: url, name: name)
            return sensitiveAttachment(
                name: name,
                byteCount: stored?.byteCount ?? fileSize(at: url) ?? 0,
                storedRelativePath: stored?.relativePath)
        }
        if ["mp4", "mov", "m4v"].contains(ext) {
            let stored = await storeOriginalCopy(url: url, name: name)
            do {
                return try await videoAttachment(
                    url: url, name: name, previewPath: url.path,
                    storedRelativePath: stored?.relativePath,
                    byteCount: stored?.byteCount ?? fileSize(at: url))
            } catch {
                // 处理失败不留已复制的原文件残留。
                if let relativePath = stored?.relativePath {
                    AIAttachmentFileStore.deleteUnreferencedStoredFiles(
                        candidates: [relativePath], retainedPaths: [])
                }
                throw error
            }
        }
        if ["mp3", "m4a", "wav", "aac", "caf", "flac", "aiff", "amr"].contains(ext) {
            let stored = await storeOriginalCopy(url: url, name: name)
            let audioDuration = try? await AVURLAsset(url: url)
                .load(.duration)
            let audioSeconds = audioDuration.map(CMTimeGetSeconds)
            let result = await transcribeAudio(url: url)
            if let transcript = result.text {
                return AIAttachment(
                    kind: .file, name: name, mimeType: mimeType(for: ext),
                    note: "音频已在本机转写（中文 zh-CN），文本随消息发送。",
                    transcript: transcript,
                    durationSeconds: (audioSeconds?.isFinite == true
                                      && (audioSeconds ?? 0) > 0)
                        ? audioSeconds : nil,
                    storedRelativePath: stored?.relativePath,
                    byteCount: stored?.byteCount ?? fileSize(at: url))
            }
            return unrecognizedAttachment(
                name: name, ext: ext, byteCount: fileSize(at: url) ?? 0,
                reason: "音频未转写（\(result.failureReason ?? "转写失败")）",
                storedRelativePath: stored?.relativePath)
        }
        // 其余同步解析全部放后台，不阻塞主线程
        return try await Task.detached(priority: .userInitiated) {
            try parseFileAttachment(url: url, name: name, ext: ext)
        }.value
    }

    /// 原文件复制放后台（大视频不卡主线程）；只供本地直接显示。
    private static func storeOriginalCopy(
        url: URL, name: String) async -> AIAttachmentFileStore.StoredFile? {
        await Task.detached(priority: .userInitiated) {
            AIAttachmentFileStore.storeCopy(from: url, originalName: name)
        }.value
    }

    /// 后台同步解析：图片/PDF/Office/zip/文本/二进制判定。
    private static func parseFileAttachment(url: URL, name: String,
                                            ext: String) throws -> AIAttachment {
        let data: Data
        do { data = try Data(contentsOf: url) } catch {
            throw AIAttachmentContentError.fileUnreadable(name)
        }
        if AIAttachmentLimits.exceedsLimit(
            size: data.count, limit: AIAttachmentLimits.maxFileBytes) {
            throw AIAttachmentContentError.fileTooLarge(
                name, data.count, AIAttachmentLimits.maxFileBytes)
        }
        let stored = AIAttachmentFileStore.storeCopy(from: url,
                                                     originalName: name)
        // 敏感文件名（backup/secret/token/key/password/credential
        // 等）整份拦截：不解析正文、不显示、不发送。
        if isSensitiveAttachmentName(name) {
            return sensitiveAttachment(
                name: name, byteCount: data.count,
                storedRelativePath: stored?.relativePath)
        }

        let imageExts = ["jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "bmp", "tiff"]
        if imageExts.contains(ext), let image = UIImage(data: data),
           var att = imageAttachment(image, name: name) {
            att.storedRelativePath = stored?.relativePath
            att.byteCount = data.count
            return att
        }
        if ext == "pdf" {
            return pdfAttachment(data: data, name: name,
                                 storedRelativePath: stored?.relativePath)
        }
        if ["docx", "xlsx", "pptx"].contains(ext) {
            if let office = extractOffice(data: data, ext: ext),
               !office.text.isEmpty {
                var note = "已解析 \(ext.uppercased()) 文档并抽取文本随消息发送。"
                if office.skippedEncrypted > 0 {
                    note += "其中 \(office.skippedEncrypted) 个加密条目已跳过未抽。"
                }
                return AIAttachment(
                    kind: .file, name: name, mimeType: mimeType(for: ext),
                    textContent: cappedText(office.text,
                                            byteCount: data.count),
                    note: note,
                    storedRelativePath: stored?.relativePath,
                    byteCount: data.count)
            }
            return unrecognizedAttachment(
                name: name, ext: ext, byteCount: data.count,
                reason: "文档解析未抽到文本（可能加密或损坏）",
                storedRelativePath: stored?.relativePath)
        }
        if ext == "epub" {
            return epubAttachment(data: data, name: name,
                                  storedRelativePath: stored?.relativePath)
        }
        if ext == "zip" {
            return zipAttachment(data: data, name: name,
                                 storedRelativePath: stored?.relativePath)
        }
        if looksLikeText(data), let text = decodeText(data),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // UTF-16 文本含 NUL 字节，解码后文本本身不含 \0 才算文本
            if hasSensitiveContentMarker(text) {
                return sensitiveAttachment(
                    name: name, byteCount: data.count,
                    storedRelativePath: stored?.relativePath)
            }
            if !text.contains("\0") {
                return AIAttachment(
                    kind: .file, name: name, mimeType: "text/plain",
                    textContent: cappedText(text, byteCount: data.count),
                    storedRelativePath: stored?.relativePath,
                    byteCount: data.count)
            }
        }
        return unrecognizedAttachment(
            name: name, ext: ext, byteCount: data.count,
            reason: "二进制格式无可用解析器",
            storedRelativePath: stored?.relativePath)
    }

    static func fileSize(at url: URL) -> Int? {
        (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
    }

    private static func unrecognizedAttachment(
        name: String, ext: String, byteCount: Int, reason: String,
        storedRelativePath: String? = nil) -> AIAttachment {
        let storageNote = storedRelativePath != nil
            ? "原文件已保存供本地直接显示，但内容未发送给 AI"
            : "原文件未能保存到本地，内容未发送给 AI"
        return AIAttachment(
            kind: .file, name: name,
            note: "无法识别此文件内容（.\(ext.isEmpty ? "无扩展名" : ext)，\(byteCount) 字节）：\(reason)。\(storageNote)；如需识别，请转成 PDF、文本、图片、音频或视频后重发。",
            storedRelativePath: storedRelativePath,
            byteCount: byteCount)
    }

    private static func cappedText(_ text: String, byteCount: Int) -> String {
        var content = String(text.prefix(AIAttachmentLimits.maxTextChars))
        if text.count > AIAttachmentLimits.maxTextChars {
            content += "\n" + L10n.cf("extras.attachment.truncated", byteCount, text.count)
        }
        return content
    }

    /// 二进制粗判：前 8KB 里控制字符占比过高就不当文本，
    /// 免得 GB18030 把任意字节解成乱码冒充文本内容。
    /// 带 BOM 的 UTF-16 文本含大量 NUL，单独放行走 UTF-16 解码。
    static func looksLikeText(_ data: Data) -> Bool {
        let sample = data.prefix(8192)
        guard !sample.isEmpty else { return false }
        if sample.starts(with: [0xFF, 0xFE]) || sample.starts(with: [0xFE, 0xFF]) {
            return true
        }
        var bad = 0
        for byte in sample {
            if byte == 0 { return false }
            if byte < 0x09 || (byte > 0x0D && byte < 0x20) { bad += 1 }
        }
        return Double(bad) / Double(sample.count) < 0.02
    }

    private static func mimeType(for ext: String) -> String {
        switch ext {
        case "pdf": return "application/pdf"
        case "docx": return "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
        case "xlsx": return "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        case "pptx": return "application/vnd.openxmlformats-officedocument.presentationml.presentation"
        case "epub": return "application/epub+zip"
        case "zip": return "application/zip"
        case "mp3": return "audio/mpeg"
        case "m4a": return "audio/mp4"
        case "wav": return "audio/wav"
        default: return "application/octet-stream"
        }
    }

    // MARK: PDF

    static func pdfAttachment(data: Data, name: String,
                              storedRelativePath: String? = nil) -> AIAttachment {
        guard let doc = PDFDocument(data: data) else {
            return unrecognizedAttachment(
                name: name, ext: "pdf", byteCount: data.count,
                reason: "PDF 打开失败（可能损坏）",
                storedRelativePath: storedRelativePath)
        }
        if doc.isLocked {
            return unrecognizedAttachment(
                name: name, ext: "pdf", byteCount: data.count,
                reason: "PDF 已加密锁定，无法识别内容",
                storedRelativePath: storedRelativePath)
        }
        // 边抽边截断：累计到上限即停，不全拼接后再截
        var joined = ""
        var truncated = false
        for index in 0..<doc.pageCount {
            guard let page = doc.page(at: index) else { continue }
            let pageText = PDFTextLayout.pageText(page)
            guard !pageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { continue }
            let piece = "[第 \(index + 1) 页]\n\(pageText)"
            if joined.count + piece.count > AIAttachmentLimits.maxTextChars {
                joined += String(piece.prefix(
                    max(0, AIAttachmentLimits.maxTextChars - joined.count)))
                truncated = true
                break
            }
            if !joined.isEmpty { joined += "\n\n" }
            joined += piece
        }
        if joined.trimmingCharacters(in: .whitespacesAndNewlines).count >= 20 {
            var content = joined
            if truncated {
                content += "\n" + L10n.cf("extras.attachment.truncated",
                                          data.count, joined.count)
            }
            return AIAttachment(
                kind: .file, name: name, mimeType: "application/pdf",
                textContent: content,
                note: "PDF 共 \(doc.pageCount) 页，已抽取文本随消息发送\(truncated ? "（超长已截断）" : "")。",
                storedRelativePath: storedRelativePath,
                byteCount: data.count)
        }
        // 扫描件无文本层：渲染前几页为图片走视觉通道
        var frames: [String] = []
        for index in 0..<min(doc.pageCount, 4) {
            guard let page = doc.page(at: index) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            guard bounds.width > 0, bounds.height > 0 else { continue }
            let scale = 1024 / max(bounds.width, bounds.height)
            let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
            let image = page.thumbnail(of: size, for: .mediaBox)
            if let jpeg = image.jpegData(compressionQuality: 0.8) {
                frames.append(jpeg.base64EncodedString())
            }
        }
        if !frames.isEmpty {
            return AIAttachment(
                kind: .file, name: name, mimeType: "application/pdf",
                note: "PDF 共 \(doc.pageCount) 页且无文本层（扫描件），已渲染前 \(frames.count) 页为图片随消息发送。",
                frameBase64s: frames,
                storedRelativePath: storedRelativePath,
                byteCount: data.count)
        }
        return unrecognizedAttachment(
            name: name, ext: "pdf", byteCount: data.count,
            reason: "PDF 无文本层且页面渲染失败",
            storedRelativePath: storedRelativePath)
    }

}

// MARK: PDF 版面重排

/// PDF 文本按版面重排：page.string 常把逐字定位的标签拆成竖排单字，
/// 改用字符 bounds 按行聚类、行内按 x 排序；bounds 不可用时回退整理 page.string。
enum PDFTextLayout {
    struct CharBox: Equatable {
        var character: Character
        var x: Double
        var y: Double       // PDF 坐标原点左下，y 向上
        var width: Double
        var height: Double
        var midY: Double { y + height / 2 }
        var maxX: Double { x + width }
    }

    /// 单页版面重排字符上限，超出回退 page.string 整理，避免大页逐字开销失控。
    static let maxLayoutCharactersPerPage = 30_000

    static func pageText(_ page: PDFPage) -> String {
        // 旋转页字符 bounds 坐标系与阅读方向不一致，
        // 版面重排会错序，回退 page.string 整理版。
        guard page.rotation == 0 else {
            return tidy(page.string ?? "")
        }
        let count = page.numberOfCharacters
        if count > 0, count <= maxLayoutCharactersPerPage,
           let raw = page.string, raw.count == count {
            var boxes: [CharBox] = []
            boxes.reserveCapacity(count)
            var usable = true
            for (index, character) in raw.enumerated() {
                if character == "\n" || character == "\r" { continue }
                let bounds = page.characterBounds(at: index)
                if bounds.isNull || bounds.isInfinite {
                    usable = false
                    break
                }
                boxes.append(CharBox(character: character,
                                     x: Double(bounds.origin.x),
                                     y: Double(bounds.origin.y),
                                     width: Double(bounds.width),
                                     height: Double(bounds.height)))
            }
            if usable, boxes.contains(where: { $0.height > 0 }),
               let laidOut = layoutTextIfSingleColumn(boxes: boxes) {
                return laidOut
            }
            // 双栏版面逐行重排会左右交错，落到下方回退
            // page.string 整理版（其顺序通常按栏）。
        }
        return tidy(page.string ?? "")
    }

    /// 字符盒按行聚类：自上而下（y 大在前），y 容差行高比例。
    static func clusterLines(boxes: [CharBox]) -> [[CharBox]] {
        let glyphs = boxes.filter { !$0.character.isWhitespace }
        let sorted = glyphs.sorted {
            if abs($0.midY - $1.midY) > 0.01 { return $0.midY > $1.midY }
            return $0.x < $1.x
        }
        var lines: [[CharBox]] = []
        for box in sorted {
            if var last = lines.last, let anchor = last.first {
                let tolerance = max(2.0, 0.5 * max(anchor.height, box.height))
                if abs(box.midY - anchor.midY) <= tolerance {
                    last.append(box)
                    lines[lines.count - 1] = last
                    continue
                }
            }
            lines.append([box])
        }
        return lines
    }

    /// 双栏检测：多行同时有左右两段长文本（各 ≥8 字）且
    /// 段间大间距、分隔位置大致一致，逐行重排会左右栏
    /// 交错。表格短单元格（段长不足）不算双栏，行序正确。
    static func isTwoColumn(boxes: [CharBox]) -> Bool {
        let lines = clusterLines(boxes: boxes)
        guard lines.count >= 4 else { return false }
        var twoSegmentRows = 0
        var gutterCenters: [Double] = []
        for line in lines {
            let row = line.sorted { $0.x < $1.x }
            // 找行内最大间距作为候选栏间隔
            var bestGap = 0.0
            var bestIndex: Int?
            for index in 1..<row.count {
                let gap = row[index].x - row[index - 1].maxX
                if gap > bestGap { bestGap = gap; bestIndex = index }
            }
            guard let split = bestIndex else { continue }
            let unit = max(row.map(\.height).max() ?? 1, 1)
            let leftCount = split
            let rightCount = row.count - split
            if bestGap > 2.2 * unit, leftCount >= 8, rightCount >= 8 {
                twoSegmentRows += 1
                gutterCenters.append(
                    (row[split - 1].maxX + row[split].x) / 2)
            }
        }
        guard twoSegmentRows >= 3,
              Double(twoSegmentRows) >= Double(lines.count) * 0.4
        else { return false }
        // 栏间隔位置大致一致（散布不超过行宽两成）才算双栏，
        // 避免参差表格误判。
        guard let minCenter = gutterCenters.min(),
              let maxCenter = gutterCenters.max() else { return false }
        let span = (boxes.map(\.maxX).max() ?? 0)
            - (boxes.map(\.x).min() ?? 0)
        return span > 0 && maxCenter - minCenter <= span * 0.2
    }

    /// 单栏才版面重排；双栏返回 nil 由调用方回退整理版。
    static func layoutTextIfSingleColumn(boxes: [CharBox]) -> String? {
        guard !isTwoColumn(boxes: boxes) else { return nil }
        return layoutText(boxes: boxes)
    }

    /// 纯函数：字符盒按行聚类（y 容差为行高比例）、行内 x 排序、
    /// 字间距大插空格、列间大间距用双空格分隔。
    static func layoutText(boxes: [CharBox]) -> String {
        let lines = clusterLines(boxes: boxes)
        guard !lines.isEmpty else { return "" }
        var output: [String] = []
        for line in lines {
            let row = line.sorted { $0.x < $1.x }
            var text = ""
            var previous: CharBox?
            for box in row {
                if let prev = previous {
                    let gap = box.x - prev.maxX
                    let unit = max(prev.height, box.height, 1)
                    if gap > 2.2 * unit {
                        text += "  "
                    } else if gap > 0.35 * unit {
                        text += " "
                    }
                }
                text.append(box.character)
                previous = box
            }
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { output.append(trimmed) }
        }
        return output.joined(separator: "\n")
    }

    /// 回退整理：连续单字符行合并成词、行内多空格收敛、空行收敛为至多一个。
    static func tidy(_ raw: String) -> String {
        var output: [String] = []
        var singleRun = ""
        func flushSingles() {
            if !singleRun.isEmpty {
                output.append(singleRun)
                singleRun = ""
            }
        }
        for rawLine in raw.components(separatedBy: .newlines) {
            let line = rawLine
                .components(separatedBy: .whitespaces)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            if line.isEmpty {
                flushSingles()
                if let last = output.last, !last.isEmpty { output.append("") }
                continue
            }
            if line.count == 1 {
                singleRun += line
                continue
            }
            flushSingles()
            output.append(line)
        }
        flushSingles()
        while output.first?.isEmpty == true { output.removeFirst() }
        while output.last?.isEmpty == true { output.removeLast() }
        return output.joined(separator: "\n")
    }
}

extension AIAttachmentLoader {

    // MARK: Office（docx/xlsx/pptx = zip + XML）

    static func extractOfficeText(data: Data, ext: String) -> String? {
        extractOffice(data: data, ext: ext)?.text
    }

    /// Office 抽取：加密条目逐个跳过计数，不整本拒；
    /// 全部目标条目加密/抽不到才返回 nil。
    static func extractOffice(data: Data, ext: String)
        -> (text: String, skippedEncrypted: Int)? {
        guard let entries = AIZipReader.entries(in: data) else { return nil }
        var wanted: [String]
        switch ext {
        case "docx": wanted = ["word/document.xml"]
        case "xlsx":
            // 共享字符串 + 各工作表（数值单元格 <v> 在工作表里），按表序
            wanted = ["xl/sharedStrings.xml"] + entries.map(\.name)
                .filter { $0.hasPrefix("xl/worksheets/") && $0.hasSuffix(".xml") }
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        case "pptx":
            // 按幻灯片页号排序，slide2 在 slide10 前
            wanted = entries.map(\.name)
                .filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }
                .sorted { slideNumber($0) < slideNumber($1) }
        default: return nil
        }
        var joined = ""
        var extractedBytes = 0
        var skippedEncrypted = 0
        for entryName in wanted {
            if joined.count >= AIAttachmentLimits.maxTextChars { break }
            guard let entry = entries.first(where: { $0.name == entryName })
            else { continue }
            if entry.isEncrypted {
                skippedEncrypted += 1
                continue
            }
            guard extractedBytes + entry.uncompressedSize
                    <= AIAttachmentLimits.maxExtractedBytes,
                  let xmlData = AIZipReader.extract(entry, from: data),
                  let xml = String(data: xmlData, encoding: .utf8) else { continue }
            extractedBytes += entry.uncompressedSize
            // xlsx 工作表同时抽 <t> 与数值 <v>；其余只抽 <t>
            let text = extractXMLText(
                xml, includeValues: ext == "xlsx" && entryName.hasPrefix("xl/worksheets/"),
                limit: AIAttachmentLimits.maxTextChars - joined.count)
            if !text.isEmpty {
                if !joined.isEmpty { joined += "\n" }
                joined += text
            }
        }
        let trimmed = joined.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty
            ? nil : (trimmed, skippedEncrypted)
    }

    private static func slideNumber(_ name: String) -> Int {
        let digits = name.filter(\.isNumber)
        return Int(digits) ?? 0
    }

    /// 抽 XML 里所有 <*:t> 文本节点（docx w:t / xlsx t / pptx a:t 通用）；
    /// includeValues 时一并抽数值单元格 <v>。边抽边截断到 limit。
    static func extractXMLText(_ xml: String, includeValues: Bool = false,
                               limit: Int = AIAttachmentLimits.maxTextChars) -> String {
        let tags = includeValues ? "(?:t|v)" : "t"
        let pattern = "<(?:[A-Za-z0-9_]+:)?\(tags)(?:\\s[^>]*)?>(.*?)</(?:[A-Za-z0-9_]+:)?\(tags)>"
        guard let regex = try? NSRegularExpression(
            pattern: pattern, options: [.dotMatchesLineSeparators]) else { return "" }
        let range = NSRange(xml.startIndex..., in: xml)
        var joined = ""
        regex.enumerateMatches(in: xml, range: range) { match, _, stop in
            guard let match, match.numberOfRanges > 1,
                  let pieceRange = Range(match.range(at: 1), in: xml) else { return }
            let piece = unescapeXML(String(xml[pieceRange]))
            if joined.count + piece.count + 1 > limit {
                joined += String(piece.prefix(max(0, limit - joined.count)))
                stop.pointee = true
                return
            }
            if !joined.isEmpty { joined += "\n" }
            joined += piece
        }
        return joined
    }

    private static func unescapeXML(_ text: String) -> String {
        var out = text
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
        // 数字字符引用 &#123; / &#x1F600;
        if let regex = try? NSRegularExpression(pattern: "&#(x[0-9A-Fa-f]+|[0-9]+);") {
            let ns = out as NSString
            var result = ""
            var last = 0
            regex.enumerateMatches(in: out, range: NSRange(location: 0, length: ns.length)) { match, _, _ in
                guard let match else { return }
                result += ns.substring(with: NSRange(location: last,
                                                     length: match.range.location - last))
                let code = ns.substring(with: match.range(at: 1))
                let value = code.hasPrefix("x")
                    ? UInt32(code.dropFirst(), radix: 16) : UInt32(code)
                if let value, let scalar = Unicode.Scalar(value) {
                    result += String(scalar)
                }
                last = match.range.location + match.range.length
            }
            result += ns.substring(from: last)
            out = result
        }
        return out.replacingOccurrences(of: "&amp;", with: "&")
    }


    // MARK: EPUB（zip + XHTML，按 OPF spine 章节顺序抽正文）

    static func epubAttachment(data: Data, name: String,
                               storedRelativePath: String? = nil) -> AIAttachment {
        if case .failure(let failure) = AIZipReader.entriesResult(in: data) {
            return unrecognizedAttachment(
                name: name, ext: "epub", byteCount: data.count,
                reason: "EPUB 目录解析失败（\(failure.reasonText)）",
                storedRelativePath: storedRelativePath)
        }
        guard let extraction = extractEPUB(data: data),
              !extraction.text.isEmpty else {
            return unrecognizedAttachment(
                name: name, ext: "epub", byteCount: data.count,
                reason: "EPUB 未抽到正文（可能加密 DRM 或损坏）",
                storedRelativePath: storedRelativePath)
        }
        let text = extraction.text
        let truncated = text.count > AIAttachmentLimits.maxTextChars
        // 名实一致：部分抽取明说抽了几章、跳过几章及原因，
        // 不静默缺章还称按章节顺序抽取正文。
        var note = "已解析 EPUB，按章节顺序抽取正文 "
            + "\(extraction.extractedChapters)/\(extraction.totalChapters) 章"
            + "随消息发送\(truncated ? "（超长已截断）" : "")。"
        if extraction.skippedChapters > 0 {
            note += "跳过 \(extraction.skippedChapters) 章（"
                + extraction.skipSummary + "）。"
        }
        return AIAttachment(
            kind: .file, name: name, mimeType: mimeType(for: "epub"),
            textContent: cappedText(text, byteCount: data.count),
            note: note,
            storedRelativePath: storedRelativePath,
            byteCount: data.count)
    }

    /// EPUB 抽取结果：正文 + 章节计数，跳过原因分类计数，
    /// note 据此明说部分抽取，不静默缺章。
    struct EPUBExtraction {
        var text: String
        var extractedChapters: Int
        var totalChapters: Int
        var skippedMissing = 0        // spine 指向条目不存在
        var skippedSensitive = 0      // 敏感文件名只列名不抽
        var skippedOverLimit = 0      // 累计抽取上限
        var skippedEncrypted = 0      // 条目加密（DRM 只加密部分条目）
        var skippedUnreadable = 0     // 解压失败
        var skippedEmpty = 0          // 空章
        var skippedTruncated = 0      // 文本上限已满未抽
        var skippedChapters: Int {
            skippedMissing + skippedSensitive + skippedOverLimit
                + skippedEncrypted + skippedUnreadable
                + skippedEmpty + skippedTruncated
        }
        var skipSummary: String {
            var parts: [String] = []
            if skippedMissing > 0 { parts.append("缺失 \(skippedMissing)") }
            if skippedSensitive > 0 {
                parts.append("敏感文件未抽 \(skippedSensitive)")
            }
            if skippedOverLimit > 0 {
                parts.append("超抽取上限 \(skippedOverLimit)")
            }
            if skippedEncrypted > 0 {
                parts.append("加密未抽 \(skippedEncrypted)")
            }
            if skippedUnreadable > 0 {
                parts.append("无法解压 \(skippedUnreadable)")
            }
            if skippedEmpty > 0 { parts.append("空章 \(skippedEmpty)") }
            if skippedTruncated > 0 {
                parts.append("超文本上限未抽 \(skippedTruncated)")
            }
            return parts.joined(separator: "、")
        }
    }

    /// 章节路径去重保序：spine 重复 itemref 不重复抽正文。
    static func dedupedChapterPaths(_ paths: [String]) -> [String] {
        var seen: Set<String> = []
        return paths.filter { seen.insert($0).inserted }
    }

    /// 按 OPF spine 顺序抽章节 XHTML 文本；抽不到 spine 时
    /// 按文件名序抽 xhtml/html。累计抽取与文本上限沿用既有
    /// 口径，跳过逐章计数。
    static func extractEPUB(data: Data) -> EPUBExtraction? {
        guard let entries = AIZipReader.entries(in: data) else { return nil }
        let byName = Dictionary(entries.map { ($0.name, $0) },
                                uniquingKeysWith: { first, _ in first })
        let spine = epubSpinePaths(data: data, byName: byName)
        var chapterPaths = spine.paths
        var totalChapters = spine.total
        var skippedMissing = spine.missing
        if chapterPaths.isEmpty {
            chapterPaths = entries.map(\.name)
                .filter { isEPUBContentPath($0) }
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            totalChapters = chapterPaths.count
            skippedMissing = 0
        }
        chapterPaths = dedupedChapterPaths(chapterPaths)
        // 去重后总数按实际唯一章节计，缺失章另计入总数
        totalChapters = chapterPaths.count + skippedMissing
        var result = EPUBExtraction(
            text: "", extractedChapters: 0,
            totalChapters: totalChapters,
            skippedMissing: skippedMissing)
        var joined = ""
        var extractedBytes = 0
        for (index, path) in chapterPaths.enumerated() {
            if joined.count >= AIAttachmentLimits.maxTextChars {
                result.skippedTruncated += chapterPaths.count - index
                break
            }
            if isSensitiveZipEntry(path) {
                result.skippedSensitive += 1
                continue
            }
            guard let entry = byName[path] else {
                result.skippedMissing += 1
                continue
            }
            // 条目级加密只跳过该章：DRM 常只加密字体/图片，
            // 正文明文照抽；spine 全加密才整本无正文失败。
            if entry.isEncrypted {
                result.skippedEncrypted += 1
                continue
            }
            // 超限只跳单章继续后续小章：首章超限/目录
            // uncompressedSize 虚报不一票否决整本，已抽
            // 部分保留发送并在 note 明说 N/M 章。
            guard extractedBytes + entry.uncompressedSize
                    <= AIAttachmentLimits.maxEPUBScannedBytes else {
                result.skippedOverLimit += 1
                continue
            }
            guard let chapterData = AIZipReader.extract(entry, from: data)
            else {
                result.skippedUnreadable += 1
                continue
            }
            // 按实际解压字节计扫描量，不信目录虚报值
            extractedBytes += chapterData.count
            let html = String(data: chapterData, encoding: .utf8)
                ?? decodeText(chapterData) ?? ""
            let text = htmlToText(
                html, limit: AIAttachmentLimits.maxTextChars - joined.count)
            if text.isEmpty {
                result.skippedEmpty += 1
                continue
            }
            if !joined.isEmpty { joined += "\n\n" }
            joined += text
            result.extractedChapters += 1
        }
        let trimmed = joined.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        result.text = trimmed
        return result
    }

    static func extractEPUBText(data: Data) -> String? {
        extractEPUB(data: data)?.text
    }

    private static func isEPUBContentPath(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        return ["xhtml", "html", "htm"].contains(ext)
    }

    /// container.xml 找 OPF，OPF manifest 建 id→href，spine 定顺序。
    /// total 为 spine 内容章总数，missing 为指向条目不存在数，
    /// 供 note 明说部分抽取。
    private static func epubSpinePaths(
        data: Data, byName: [String: AIZipEntry])
        -> (paths: [String], total: Int, missing: Int) {
        func xmlText(_ path: String) -> String? {
            guard let entry = byName[path],
                  entry.uncompressedSize <= 20_000_000,
                  let entryData = AIZipReader.extract(entry, from: data)
            else { return nil }
            return String(data: entryData, encoding: .utf8)
                ?? decodeText(entryData)
        }
        var opfPath: String?
        if let container = xmlText("META-INF/container.xml") {
            opfPath = xmlAttribute("full-path", in: container)
        }
        if opfPath == nil || byName[opfPath!] == nil {
            opfPath = byName.keys.first {
                ($0 as NSString).pathExtension.lowercased() == "opf"
            }
        }
        guard let opfPath, let opf = xmlText(opfPath) else {
            return ([], 0, 0)
        }
        // manifest: <item id=".." href=".." media-type=".."/>
        var manifest: [String: String] = [:]
        for tag in xmlTags(named: "item", in: opf) {
            if let id = xmlAttribute("id", in: tag),
               let href = xmlAttribute("href", in: tag) {
                manifest[id] = href
            }
        }
        // spine: <itemref idref=".."/> 顺序即阅读顺序
        var paths: [String] = []
        var total = 0
        var missing = 0
        for tag in xmlTags(named: "itemref", in: opf) {
            guard let idref = xmlAttribute("idref", in: tag),
                  let href = manifest[idref] else { continue }
            let resolved = epubResolvedPath(opfPath: opfPath, href: href)
            guard isEPUBContentPath(resolved) else { continue }
            total += 1
            if byName[resolved] != nil {
                paths.append(resolved)
            } else {
                missing += 1
            }
        }
        return (paths, total, missing)
    }

    /// href 相对 OPF 目录解析：去锚点、百分号解码、消 . 与 .. 段。
    static func epubResolvedPath(opfPath: String, href: String) -> String {
        let noFragment = href.split(separator: "#").first.map(String.init) ?? href
        let decoded = noFragment.removingPercentEncoding ?? noFragment
        let baseDir = (opfPath as NSString).deletingLastPathComponent
        let joined = baseDir.isEmpty ? decoded : baseDir + "/" + decoded
        var parts: [String] = []
        for part in joined.split(separator: "/") {
            if part == "." { continue }
            if part == ".." {
                if !parts.isEmpty { parts.removeLast() }
                continue
            }
            parts.append(String(part))
        }
        return parts.joined(separator: "/")
    }

    private static func xmlTags(named name: String, in xml: String) -> [String] {
        let pattern = "<(?:[A-Za-z0-9_]+:)?\(name)\\b[^>]*>"
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return []
        }
        let ns = xml as NSString
        return regex.matches(in: xml, range: NSRange(location: 0, length: ns.length))
            .map { ns.substring(with: $0.range) }
    }

    private static func xmlAttribute(_ name: String, in tag: String) -> String? {
        let pattern = "\\b\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(
                in: tag, range: NSRange(location: 0, length: (tag as NSString).length))
        else { return nil }
        let ns = tag as NSString
        for group in 1...2 where match.range(at: group).location != NSNotFound {
            return unescapeXML(ns.substring(with: match.range(at: group)))
        }
        return nil
    }

    /// XHTML 转纯文本：去 script/style/head，块级标签转换行，
    /// 其余标签剥除，实体解码，连续空行收敛。边转边截断到 limit。
    static func htmlToText(_ html: String,
                           limit: Int = AIAttachmentLimits.maxTextChars) -> String {
        // 转换前截断输入：大章全量正则内存耗时不受 limit
        // 约束。输入上限与输出 limit 成比例（标签开销预留），
        // 超出部分正文反正会被 limit 截断。
        let inputCap = max(limit, 0) * 6 + 10_000
        var text = html.count > inputCap
            ? String(html.prefix(inputCap)) : html
        for block in ["script", "style", "head"] {
            // (?s) 跨行匹配：多行 head/script/style 整块去除，
            // 不漏入正文污染并耗抽取上限。
            text = text.replacingOccurrences(
                of: "(?s)<\(block)\\b[^>]*>.*?</\(block)>",
                with: " ", options: [.regularExpression, .caseInsensitive])
            // 输入截断可能切掉闭合标签，未闭合块尾部整段去除
            text = text.replacingOccurrences(
                of: "(?s)<\(block)\\b[^>]*>.*$",
                with: " ", options: [.regularExpression, .caseInsensitive])
        }
        text = text.replacingOccurrences(
            of: "<br\\s*/?>|</(?:p|div|h[1-6]|li|tr|section|article|blockquote)>",
            with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(
            of: "<[^>]+>", with: "",
            options: [.regularExpression])
        text = unescapeXML(text.replacingOccurrences(of: "&nbsp;", with: " "))
        var lines: [String] = []
        var total = 0
        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine
                .replacingOccurrences(of: "[ \\t]+", with: " ",
                                      options: [.regularExpression])
                .trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                if let last = lines.last, !last.isEmpty { lines.append("") }
                continue
            }
            if total + line.count > limit {
                lines.append(String(line.prefix(max(0, limit - total))))
                break
            }
            lines.append(line)
            total += line.count + 1
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    // MARK: zip

    /// 附件统一敏感判定：显示分类、视觉组装、文本注入共用
    /// 同一口径。敏感附件一律不直显（图片/视频/PDF/音频
    /// 都不例外）、不发送视觉帧图/正文/转写。
    /// 口径限定：只识别已知敏感文件名与已知备份标记，
    /// 不保证识别所有敏感内容（改名/无标记可绕过）。
    static func isSensitiveAttachment(_ attachment: AIAttachment) -> Bool {
        if isSensitiveAttachmentName(attachment.name) { return true }
        if let text = attachment.textContent,
           hasSensitiveContentMarker(text) { return true }
        if let transcript = attachment.transcript,
           hasSensitiveContentMarker(transcript) { return true }
        return false
    }

    /// 敏感文件名词界匹配：按分隔符与驼峰拆词，敏感词须
    /// 位于词尾（或其后仅日期/数字），backup-report、
    /// token-usage、secretary、tokenizer 等正常文件不误拦；
    /// natssh-backup、backup-2026、my-secret、api-token
    /// 等真备份/凭据仍拦。此前任意子串整份拦误伤无出口。
    static func isSensitiveAttachmentName(_ name: String) -> Bool {
        isSensitiveZipEntry(name)
    }

    /// 正文含已知加密备份标记（JSON 字段级）：只扫开头一段，
    /// 普通文章提及 encryption 一词不误拦。标记可绕过，
    /// 文案只称按已知标记拦截，不称完整阻断。
    static func hasSensitiveContentMarker(_ text: String) -> Bool {
        let head = text.prefix(8_192).lowercased()
        let markers = ["\"encrypted\"", "\"ciphertext\"", "\"salt\"",
                       "-----begin", "natssh-backup", "argossh-backup"]
        return markers.contains { head.contains($0) }
    }

    static func sensitiveAttachment(name: String, byteCount: Int,
                                    storedRelativePath: String?) -> AIAttachment {
        AIAttachment(
            kind: .file, name: name,
            note: "已按已知敏感标记拦截（\(byteCount) 字节）：正文不显示、不发送给 AI。此拦截只识别已知备份/凭据标记，不保证识别所有敏感内容。原文件已保存供本地查看；如需分析，请去除凭据/加密内容后以普通文本重发。",
            storedRelativePath: storedRelativePath,
            byteCount: byteCount)
    }

    /// 文件名拆词：分隔符（- _ . 空格等）与驼峰边界切分，
    /// 全小写。扩展名单独剔除，stem 参与匹配。
    static func sensitiveNameTokens(_ name: String) -> [String] {
        let base = (name as NSString).lastPathComponent
        let stem = (base as NSString).deletingPathExtension
        var tokens: [String] = []
        var current = ""
        var previousWasLowerOrDigit = false
        for character in stem {
            if character.isLetter || character.isNumber {
                if character.isUppercase, previousWasLowerOrDigit,
                   !current.isEmpty {
                    tokens.append(current.lowercased())
                    current = ""
                }
                current.append(character)
                previousWasLowerOrDigit = character.isLowercase
                    || character.isNumber
            } else {
                if !current.isEmpty {
                    tokens.append(current.lowercased())
                    current = ""
                }
                previousWasLowerOrDigit = false
            }
        }
        if !current.isEmpty { tokens.append(current.lowercased()) }
        return tokens
    }

    /// zip 内敏感文件名：只列名不抽内容，防凭据被主动抽进模型上下文。
    /// 与顶层附件同一词界口径（isSensitiveAttachmentName 转调本函数）。
    static func isSensitiveZipEntry(_ name: String) -> Bool {
        let lower = name.lowercased()
        let base = (lower as NSString).lastPathComponent
        if base == ".env" || base.hasPrefix(".env.") { return true }
        let sensitiveExts = ["pem", "key", "p12", "pfx", "keystore", "jks"]
        if sensitiveExts.contains((base as NSString).pathExtension) { return true }
        if base == "auth.json" { return true }
        let segments = lower.split(separator: "/").map(String.init)
        if segments.contains(".aws") || segments.contains(".ssh") {
            return true
        }
        let tokens = sensitiveNameTokens(name)
        guard !tokens.isEmpty else { return false }
        // 无分隔符粘连数字：backup2026 / token123 仍拦，
        // secretary / tokenizer 等整词不拦。
        if tokens.count == 1 {
            let token = tokens[0]
            for word in ["backup", "secret", "secrets", "token", "tokens",
                         "password", "passwords", "credential",
                         "credentials", "keyfile"] where token.hasPrefix(word) {
                let rest = token.dropFirst(word.count)
                if !rest.isEmpty, rest.allSatisfy(\.isNumber) { return true }
            }
        }
        // 敏感词位于词尾，或其后仅日期/数字段：真备份/凭据；
        // 其后跟 report/usage/policy 等描述词：正常文档不误拦。
        let sensitiveWords: Set<String> = [
            "backup", "secret", "secrets", "token", "tokens",
            "password", "passwords", "passwd", "credential",
            "credentials", "key", "keyfile", "privatekey", "apikey",
        ]
        for (index, token) in tokens.enumerated()
        where sensitiveWords.contains(token) {
            let rest = tokens[(index + 1)...]
            if rest.allSatisfy({ $0.allSatisfy(\.isNumber)
                || ["tar", "gz", "bz2", "xz", "bak", "old", "copy",
                    "data", "file", "archive"].contains($0) }) {
                return true
            }
        }
        // 固定词组位于词尾（或其后仅数字）：id_rsa / private_key /
        // api_key / access_key / service-account。
        let phrases: [[String]] = [
            ["id", "rsa"], ["id", "ed25519"], ["id", "ecdsa"],
            ["private", "key"], ["api", "key"], ["access", "key"],
            ["service", "account"],
        ]
        for phrase in phrases where tokens.count >= phrase.count {
            for start in 0...(tokens.count - phrase.count)
            where Array(tokens[start..<(start + phrase.count)]) == phrase {
                let rest = tokens[(start + phrase.count)...]
                if rest.allSatisfy({ $0.allSatisfy(\.isNumber) }) {
                    return true
                }
            }
        }
        return false
    }

    static func zipAttachment(data: Data, name: String,
                              storedRelativePath: String? = nil) -> AIAttachment {
        guard let entries = AIZipReader.entries(in: data) else {
            return unrecognizedAttachment(
                name: name, ext: "zip", byteCount: data.count,
                reason: "zip 目录解析失败（可能损坏或条目过多）",
                storedRelativePath: storedRelativePath)
        }
        let files = entries.filter { !$0.name.hasSuffix("/") }
        var content = "[zip 目录，共 \(files.count) 个文件]\n"
            + files.prefix(200).map { "\($0.name)（\($0.uncompressedSize) 字节）" }
                .joined(separator: "\n")
        if files.count > 200 { content += "\n…其余 \(files.count - 200) 个文件未列出" }

        // 不主动抽配置文件类（env/conf/plist 可能含凭据）
        let textExts: Set<String> = ["txt", "md", "json", "csv", "log", "xml", "html",
                                     "htm", "yaml", "yml", "sh",
                                     "py", "js", "ts", "swift", "kt", "java", "c", "h",
                                     "cpp", "css", "sql", "toml"]
        var extracted = 0
        var skippedSensitive = 0
        var skippedEncrypted = 0
        var extractedBytes = 0
        for entry in files {
            if entry.isEncrypted {
                skippedEncrypted += 1
                continue
            }
            if isSensitiveZipEntry(entry.name) {
                skippedSensitive += 1
                continue
            }
            let ext = (entry.name as NSString).pathExtension.lowercased()
            guard textExts.contains(ext), entry.uncompressedSize <= 200_000,
                  extractedBytes + entry.uncompressedSize
                    <= AIAttachmentLimits.maxExtractedBytes,
                  content.count < AIAttachmentLimits.maxTextChars - 1_000,
                  let entryData = AIZipReader.extract(entry, from: data),
                  looksLikeText(entryData),
                  let text = decodeText(entryData) else { continue }
            extractedBytes += entry.uncompressedSize
            let room = AIAttachmentLimits.maxTextChars - content.count
            content += "\n\n[zip 内文件 \(entry.name)]\n"
                + String(text.prefix(max(0, room - entry.name.count - 16)))
            extracted += 1
        }
        var note = "zip 已列目录并抽取其中 \(extracted) 个文本文件内容随消息发送；包内二进制文件未发送。"
        if skippedSensitive > 0 {
            note += "其中 \(skippedSensitive) 个疑似敏感文件（如密钥/凭据）已跳过，只列文件名未抽内容。"
        }
        if skippedEncrypted > 0 {
            note += "其中 \(skippedEncrypted) 个加密文件已跳过，只列文件名未抽内容。"
        }
        return AIAttachment(
            kind: .file, name: name, mimeType: "application/zip",
            textContent: cappedText(content, byteCount: data.count),
            note: note,
            storedRelativePath: storedRelativePath,
            byteCount: data.count)
    }
}

/// continuation 只 resume 一次的闸门（回调与超时竞态）。
private final class ResumeOnceGate<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func resume(_ continuation: CheckedContinuation<Value, Never>, returning value: Value) {
        lock.lock()
        defer { lock.unlock() }
        guard !done else { return }
        done = true
        continuation.resume(returning: value)
    }
}

/// 转写任务引用盒（取消时从外部停任务）。
private final class RecognitionTaskBox: @unchecked Sendable {
    var task: SFSpeechRecognitionTask?
}

// MARK: - 最小 zip 读取（中央目录 + stored/deflate）

struct AIZipEntry: Equatable {
    var name: String
    var method: UInt16
    var compressedSize: Int
    var uncompressedSize: Int
    var localHeaderOffset: Int
    /// 条目级加密标志：只跳过该条目，不整包失败
    /// （DRM EPUB 常只加密字体/图片，正文明文）。
    var isEncrypted = false
}

enum AIZipReader {
    private static let maxEntryBytes = 20_000_000

    /// 目录解析失败原因细分，note 明说不笼统。
    enum EntriesFailure {
        case notZip          // 无中央目录签名：损坏或不是 zip
        case tooManyEntries  // 条目数超上限
        case corrupt         // 目录结构损坏/截断
        // 条目加密不整包失败：逐条目标记 isEncrypted 跳过
        var reasonText: String {
            switch self {
            case .notZip: return "文件损坏或不是有效的 EPUB 包"
            case .tooManyEntries:
                return "条目过多，超过 \(AIAttachmentLimits.maxZipEntries) 条上限"
            case .corrupt: return "目录结构损坏"
            }
        }
    }

    enum EntriesResult {
        case success([AIZipEntry])
        case failure(EntriesFailure)
    }

    static func entries(in data: Data) -> [AIZipEntry]? {
        if case .success(let entries) = entriesResult(in: data) {
            return entries
        }
        return nil
    }

    static func entriesResult(in data: Data) -> EntriesResult {
        // 找 End Of Central Directory（签名 0x06054b50），从尾部向前扫
        guard data.count >= 22 else { return .failure(.notZip) }
        let scanStart = max(0, data.count - 65_557)
        var eocdOffset: Int?
        var index = data.count - 22
        while index >= scanStart {
            if readUInt32(data, index) == 0x0605_4b50 {
                eocdOffset = index
                break
            }
            index -= 1
        }
        guard let eocd = eocdOffset else { return .failure(.notZip) }
        let total = Int(readUInt16(data, eocd + 10))
        // 条目数上限：防恶意/异常 zip 撑爆内存
        guard total <= AIAttachmentLimits.maxZipEntries else {
            return .failure(.tooManyEntries)
        }
        var offset = Int(readUInt32(data, eocd + 16))
        var result: [AIZipEntry] = []
        result.reserveCapacity(total)
        for _ in 0..<total {
            guard offset + 46 <= data.count,
                  readUInt32(data, offset) == 0x0201_4b50 else {
                return .failure(.corrupt)
            }
            // 通用标志 bit0 = 条目加密：逐条目标记跳过，
            // 不整包失败（字体/图片加密不波及正文明文）
            let isEncrypted = readUInt16(data, offset + 8) & 0x0001 != 0
            let method = readUInt16(data, offset + 10)
            let compressed = Int(readUInt32(data, offset + 20))
            let uncompressed = Int(readUInt32(data, offset + 24))
            let nameLength = Int(readUInt16(data, offset + 28))
            let extraLength = Int(readUInt16(data, offset + 30))
            let commentLength = Int(readUInt16(data, offset + 32))
            let localOffset = Int(readUInt32(data, offset + 42))
            let nameStart = offset + 46
            guard nameStart + nameLength <= data.count else {
                return .failure(.corrupt)
            }
            let nameData = data.subdata(in: nameStart..<(nameStart + nameLength))
            let name = String(data: nameData, encoding: .utf8)
                ?? String(decoding: nameData, as: UTF8.self)
            result.append(AIZipEntry(name: name, method: method,
                                     compressedSize: compressed,
                                     uncompressedSize: uncompressed,
                                     localHeaderOffset: localOffset,
                                     isEncrypted: isEncrypted))
            offset = nameStart + nameLength + extraLength + commentLength
        }
        return .success(result)
    }

    static func extract(_ entry: AIZipEntry, from data: Data) -> Data? {
        let offset = entry.localHeaderOffset
        guard !entry.isEncrypted,
              offset + 30 <= data.count,
              readUInt32(data, offset) == 0x0403_4b50,
              entry.uncompressedSize <= maxEntryBytes else { return nil }
        let nameLength = Int(readUInt16(data, offset + 26))
        let extraLength = Int(readUInt16(data, offset + 28))
        let dataStart = offset + 30 + nameLength + extraLength
        let dataEnd = dataStart + entry.compressedSize
        guard dataStart >= 0, dataEnd <= data.count else { return nil }
        let compressed = data.subdata(in: dataStart..<dataEnd)
        switch entry.method {
        case 0:
            return compressed
        case 8:
            return inflate(compressed, expectedSize: entry.uncompressedSize)
        default:
            return nil
        }
    }

    /// raw deflate 解压（Compression 框架 COMPRESSION_ZLIB 即 DEFLATE 流）。
    private static func inflate(_ data: Data, expectedSize: Int) -> Data? {
        guard expectedSize > 0 else { return Data() }
        var destination = Data(count: expectedSize)
        let written = destination.withUnsafeMutableBytes { dst -> Int in
            data.withUnsafeBytes { src -> Int in
                guard let dstBase = dst.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let srcBase = src.baseAddress?.assumingMemoryBound(to: UInt8.self)
                else { return 0 }
                return compression_decode_buffer(
                    dstBase, expectedSize, srcBase, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expectedSize else { return nil }
        return destination
    }

    private static func readUInt16(_ data: Data, _ offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= data.count else { return 0 }
        return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32(_ data: Data, _ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= data.count else { return 0 }
        return UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
}

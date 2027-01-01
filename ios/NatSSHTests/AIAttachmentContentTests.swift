import XCTest
import Compression
@testable import NatSSH

final class AIAttachmentContentTests: XCTestCase {

    // MARK: 视频帧数逻辑

    func testVideoFrameCount() {
        XCTAssertEqual(AIAttachmentLoader.videoFrameCount(durationSeconds: 3), 4)
        XCTAssertEqual(AIAttachmentLoader.videoFrameCount(durationSeconds: 10), 6)
        XCTAssertEqual(AIAttachmentLoader.videoFrameCount(durationSeconds: 20), 8)
        XCTAssertEqual(AIAttachmentLoader.videoFrameCount(durationSeconds: 45), 10)
        XCTAssertEqual(AIAttachmentLoader.videoFrameCount(durationSeconds: 300), 12)
    }

    // MARK: 图片编码真像素封顶（相机大图不被屏幕倍率放大）

    func testImageTargetPixelSize() {
        // 相机横图 4032×3024 → 长边 1568，宽高比不变
        let landscape = AIImageEncodingLogic.targetPixelSize(
            sourceWidth: 4032, sourceHeight: 3024)
        XCTAssertEqual(landscape.width, 1568)
        XCTAssertEqual(landscape.height, 1176)
        // 竖图方向不交换：3024×4032 → 1176×1568
        let portrait = AIImageEncodingLogic.targetPixelSize(
            sourceWidth: 3024, sourceHeight: 4032)
        XCTAssertEqual(portrait.width, 1176)
        XCTAssertEqual(portrait.height, 1568)
        // 小图不放大
        let small = AIImageEncodingLogic.targetPixelSize(
            sourceWidth: 800, sourceHeight: 600)
        XCTAssertEqual(small.width, 800)
        XCTAssertEqual(small.height, 600)
        // 恰在上限不缩放；极端长图短边至少 1px
        let exact = AIImageEncodingLogic.targetPixelSize(
            sourceWidth: 1568, sourceHeight: 100)
        XCTAssertEqual(exact.width, 1568)
        XCTAssertEqual(exact.height, 100)
        let strip = AIImageEncodingLogic.targetPixelSize(
            sourceWidth: 10000, sourceHeight: 10)
        XCTAssertEqual(strip.width, 1568)
        XCTAssertEqual(strip.height, 2)
    }

    func testImageEncodingAttempts() {
        // 相机大图步进：1568/0.8 起，逐级降质量与尺寸
        let camera = AIImageEncodingLogic.attempts(sourceLongSide: 4032)
        XCTAssertEqual(camera.first, .init(maxSide: 1568, quality: 0.8))
        XCTAssertEqual(camera.map(\.maxSide), [1568, 1568, 1254, 1004, 784])
        XCTAssertEqual(camera.map(\.quality), [0.8, 0.65, 0.65, 0.6, 0.55])
        // 小图步进不超源长边、不放大
        let small = AIImageEncodingLogic.attempts(sourceLongSide: 800)
        XCTAssertEqual(small.first?.maxSide, 800)
        XCTAssertTrue(small.allSatisfy { $0.maxSide <= 800 })
        // 体积接受判定：上限内接受，超限继续降级，最后一步接受
        XCTAssertTrue(AIImageEncodingLogic.accepts(
            byteCount: AIImageEncodingLogic.maxJPEGBytes,
            attemptIndex: 0, attemptCount: 5))
        XCTAssertFalse(AIImageEncodingLogic.accepts(
            byteCount: AIImageEncodingLogic.maxJPEGBytes + 1,
            attemptIndex: 0, attemptCount: 5))
        XCTAssertTrue(AIImageEncodingLogic.accepts(
            byteCount: AIImageEncodingLogic.maxJPEGBytes + 1,
            attemptIndex: 4, attemptCount: 5))
    }

    // MARK: 旧附件 JSON 解码兼容（无 frameBase64s/transcript/durationSeconds）

    func testLegacyAttachmentDecoding() throws {
        let json = """
        {"id":"11111111-1111-1111-1111-111111111111","kind":"video",
         "name":"video.mov","mimeType":"video/quicktime",
         "note":"旧占位说明","previewPath":"/tmp/video.mov"}
        """
        let att = try JSONDecoder().decode(AIAttachment.self, from: Data(json.utf8))
        XCTAssertEqual(att.kind, .video)
        XCTAssertEqual(att.frameBase64s, [])
        XCTAssertNil(att.transcript)
        XCTAssertNil(att.durationSeconds)
        XCTAssertNil(att.storedRelativePath)
        XCTAssertNil(att.byteCount)
        XCTAssertEqual(att.visualBase64s, [])

        let imageJSON = """
        {"kind":"image","name":"photo.jpg","mimeType":"image/jpeg","base64":"aGVsbG8="}
        """
        let image = try JSONDecoder().decode(AIAttachment.self, from: Data(imageJSON.utf8))
        XCTAssertEqual(image.visualBase64s, ["aGVsbG8="])
    }

    func testAttachmentRoundTripKeepsFramesAndTranscript() throws {
        let att = AIAttachment(kind: .video, name: "v.mov", note: "n",
                               frameBase64s: ["Zm9v", "YmFy"],
                               transcript: "你好", durationSeconds: 12.5,
                               storedRelativePath: "Attachments/id-v.mov",
                               byteCount: 123_456)
        let data = try JSONEncoder().encode(att)
        let decoded = try JSONDecoder().decode(AIAttachment.self, from: data)
        XCTAssertEqual(decoded, att)
        XCTAssertEqual(decoded.visualBase64s, ["Zm9v", "YmFy"])
        XCTAssertEqual(decoded.storedRelativePath, "Attachments/id-v.mov")
        XCTAssertEqual(decoded.byteCount, 123_456)
    }

    // MARK: 直接显示纯逻辑（分类 / 路径安全 / 格式化 / 截断）

    func testDisplayCategoryClassification() {
        XCTAssertEqual(AIAttachmentDisplayLogic.category(
            for: AIAttachment(kind: .image, name: "a.jpg")), .image)
        XCTAssertEqual(AIAttachmentDisplayLogic.category(
            for: AIAttachment(kind: .video, name: "a.mov")), .video)
        XCTAssertEqual(AIAttachmentDisplayLogic.category(
            for: AIAttachment(kind: .file, name: "a.PDF")), .pdf)
        XCTAssertEqual(AIAttachmentDisplayLogic.category(
            for: AIAttachment(kind: .file, name: "a.m4a",
                              transcript: "你好")), .audio)
        XCTAssertEqual(AIAttachmentDisplayLogic.category(
            for: AIAttachment(kind: .file, name: "a.docx",
                              textContent: "正文")), .text)
        XCTAssertEqual(AIAttachmentDisplayLogic.category(
            for: AIAttachment(kind: .file, name: "a.bin",
                              note: "无法识别")), .unrecognized)
        // 旧音频只有转写、无扩展名线索时仍按音频显示转写
        XCTAssertEqual(AIAttachmentDisplayLogic.category(
            for: AIAttachment(kind: .file, name: "voice",
                              transcript: "你好")), .audio)
    }

    func testSafeRelativePathResolution() {
        let workspace = URL(fileURLWithPath: "/tmp/AIWorkspace")
        XCTAssertTrue(AIAttachmentDisplayLogic.isSafeRelativePath(
            "Attachments/id-photo.jpg"))
        for bad in ["", "/etc/passwd", "../secret", "Attachments/../secret",
                    "Attachments//a.jpg", "./a.jpg", "Attachments\\a.jpg"] {
            XCTAssertFalse(AIAttachmentDisplayLogic.isSafeRelativePath(bad), bad)
            XCTAssertNil(AIAttachmentDisplayLogic.resolvedURL(
                relativePath: bad, workspaceURL: workspace), bad)
        }
        XCTAssertTrue(
            AIAttachmentDisplayLogic.resolvedURL(
                relativePath: "Attachments/id-photo.jpg",
                workspaceURL: workspace)?.path
                .hasSuffix("/AIWorkspace/Attachments/id-photo.jpg") == true)
    }

    func testUniqueStoredFileNameAndFormatting() {
        let id = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        // 存储名只用 UUID + 扩展名，原文件名不落盘。
        XCTAssertEqual(
            AIAttachmentDisplayLogic.uniqueStoredFileName(
                originalName: "folder/photo.JPG", id: id),
            "11111111-1111-1111-1111-111111111111.jpg")
        let sensitive = AIAttachmentDisplayLogic.uniqueStoredFileName(
            originalName: "my-secret-password.pdf", id: id)
        XCTAssertEqual(sensitive,
                       "11111111-1111-1111-1111-111111111111.pdf")
        XCTAssertFalse(sensitive.contains("secret"))
        XCTAssertEqual(
            AIAttachmentDisplayLogic.uniqueStoredFileName(
                originalName: "noextension", id: id),
            "11111111-1111-1111-1111-111111111111")
        XCTAssertEqual(
            AIAttachmentDisplayLogic.uniqueStoredFileName(
                originalName: "", id: id),
            "11111111-1111-1111-1111-111111111111")
        XCTAssertEqual(AIAttachmentDisplayLogic.formattedDuration(65), "1:05")
        XCTAssertEqual(AIAttachmentDisplayLogic.formattedDuration(3661),
                       "1:01:01")
        XCTAssertNil(AIAttachmentDisplayLogic.formattedDuration(nil))
        XCTAssertNil(AIAttachmentDisplayLogic.formattedByteCount(nil))
        XCTAssertNotNil(AIAttachmentDisplayLogic.formattedByteCount(2048))
    }

    func testVisibleTextTruncation() {
        let short = AIAttachmentDisplayLogic.visibleText("你好", limit: 10)
        XCTAssertEqual(short, AIAttachmentVisibleText(text: "你好",
                                                      truncated: false))
        let exact = AIAttachmentDisplayLogic.visibleText("12345", limit: 5)
        XCTAssertEqual(exact, AIAttachmentVisibleText(text: "12345",
                                                      truncated: false))
        let long = AIAttachmentDisplayLogic.visibleText(
            String(repeating: "字", count: 20), limit: 5)
        XCTAssertEqual(long.text.count, 5)
        XCTAssertTrue(long.truncated)
    }

    func testAttachmentCardPreviewCappedAt300() {
        XCTAssertEqual(AIAttachmentDisplayLogic.maxVisibleTextChars, 300)
        let visible = AIAttachmentDisplayLogic.visibleText(
            String(repeating: "字", count: 2_000),
            limit: AIAttachmentDisplayLogic.maxVisibleTextChars)
        XCTAssertEqual(visible.text.count, 300)
        XCTAssertTrue(visible.truncated)
    }

    func testSensitiveAttachmentNameAndContentMarker() {
        XCTAssertTrue(AIAttachmentLoader.isSensitiveAttachmentName(
            "argossh-backup-2026.json"))
        XCTAssertTrue(AIAttachmentLoader.isSensitiveAttachmentName(
            "my-secret.txt"))
        XCTAssertTrue(AIAttachmentLoader.isSensitiveAttachmentName(
            "api-token.json"))
        XCTAssertTrue(AIAttachmentLoader.isSensitiveAttachmentName(
            "server-key.pem"))
        XCTAssertFalse(AIAttachmentLoader.isSensitiveAttachmentName(
            "小说.epub"))
        XCTAssertFalse(AIAttachmentLoader.isSensitiveAttachmentName(
            "report.pdf"))
        XCTAssertTrue(AIAttachmentLoader.hasSensitiveContentMarker(
            "{\"encrypted\":\"abc\",\"salt\":\"x\"}"))
        XCTAssertFalse(AIAttachmentLoader.hasSensitiveContentMarker(
            "这篇文章讨论 encryption 的历史"))
        let blocked = AIAttachmentLoader.sensitiveAttachment(
            name: "argossh-backup.json", byteCount: 123,
            storedRelativePath: nil)
        XCTAssertNil(blocked.textContent)
        // 文案口径限定已知标记，不称完整阻断。
        XCTAssertTrue(blocked.note?.contains("已按已知敏感标记拦截") == true)
        XCTAssertTrue(blocked.note?.contains("不保证识别所有敏感内容") == true)
    }

    func testSensitiveNameWordBoundaries() {
        // 真备份/凭据仍拦
        for name in ["natssh-backup.json", "argossh-backup.json", "backup.json",
                     "backup-20261231.zip", "backup.tar.gz",
                     "my-backup.mov", "client-secret.json",
                     "apiToken.txt", "credentials.json",
                     "backup2026.json", "private-key.pem",
                     "service-account.json"] {
            XCTAssertTrue(AIAttachmentLoader.isSensitiveAttachmentName(name),
                          name)
        }
        // 正常文件不误拦：描述词后缀 / 整词含敏感子串
        for name in ["backup-report.pdf", "backup-plan.md",
                     "token-usage.csv", "secret-menu.txt",
                     "password-policy.pdf", "secretary.txt",
                     "tokenizer.py", "keyboard.jpg",
                     "monkey.png", "backupReport.docx"] {
            XCTAssertFalse(AIAttachmentLoader.isSensitiveAttachmentName(name),
                           name)
        }
    }

    func testSensitiveVisualAttachmentsNotDirectDisplayed() {
        // 敏感图片/视频/PDF/音频统一判定，显示分类降为文件卡，
        // 不直显视觉内容。
        let image = AIAttachment(kind: .image, name: "my-secret.jpg",
                                 mimeType: "image/jpeg", base64: "aGVsbG8=")
        let video = AIAttachment(kind: .video, name: "backup.mov",
                                 mimeType: "video/quicktime",
                                 frameBase64s: ["aGVsbG8="],
                                 transcript: "转写")
        let pdf = AIAttachment(kind: .file, name: "api-token.pdf",
                               mimeType: "application/pdf",
                               frameBase64s: ["aGVsbG8="])
        let audio = AIAttachment(kind: .file, name: "password.m4a",
                                 mimeType: "audio/mp4",
                                 transcript: "转写")
        for att in [image, video, pdf, audio] {
            XCTAssertTrue(AIAttachmentLoader.isSensitiveAttachment(att),
                          att.name)
            XCTAssertEqual(AIAttachmentDisplayLogic.category(for: att),
                           .unrecognized, att.name)
        }
        // 正常视觉附件不受影响
        let normal = AIAttachment(kind: .image, name: "photo.jpg",
                                  mimeType: "image/jpeg", base64: "aGVsbG8=")
        XCTAssertFalse(AIAttachmentLoader.isSensitiveAttachment(normal))
        XCTAssertEqual(AIAttachmentDisplayLogic.category(for: normal),
                       .image)
        // 正文已知标记同样统一判定
        let marked = AIAttachment(kind: .file, name: "data.json",
                                  textContent: "{\"encrypted\":\"x\"}")
        XCTAssertTrue(AIAttachmentLoader.isSensitiveAttachment(marked))
    }

    func testHasNonWhitespaceLimitedScan() {
        XCTAssertFalse(AIAttachmentDisplayLogic.hasNonWhitespace(nil))
        XCTAssertFalse(AIAttachmentDisplayLogic.hasNonWhitespace(""))
        XCTAssertFalse(AIAttachmentDisplayLogic.hasNonWhitespace(
            "  \n\t  "))
        XCTAssertTrue(AIAttachmentDisplayLogic.hasNonWhitespace(
            "  \n 正文"))
        // 超出扫描上限才出现的内容按无内容（限量判断口径）。
        XCTAssertFalse(AIAttachmentDisplayLogic.hasNonWhitespace(
            String(repeating: " ", count: 100) + "正文", scanLimit: 10))
        XCTAssertEqual(AIAttachmentDisplayLogic.category(
            for: AIAttachment(kind: .file, name: "a.docx",
                              textContent: "  \n  ")), .unrecognized)
    }

    func testAllowedPreviewURLWhitelist() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory
            .appendingPathComponent("preview-test-\(UUID().uuidString)",
                                    isDirectory: true)
        let allowed = base.appendingPathComponent("allowed",
                                                  isDirectory: true)
        let outside = base.appendingPathComponent("outside",
                                                  isDirectory: true)
        try fm.createDirectory(at: allowed, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: base) }
        let insideFile = allowed.appendingPathComponent("video.mov")
        let outsideFile = outside.appendingPathComponent("secret.txt")
        try Data("v".utf8).write(to: insideFile)
        try Data("s".utf8).write(to: outsideFile)

        XCTAssertNotNil(AIAttachmentDisplayLogic.allowedPreviewURL(
            path: insideFile.path, allowedRoots: [allowed]))
        XCTAssertNil(AIAttachmentDisplayLogic.allowedPreviewURL(
            path: outsideFile.path, allowedRoots: [allowed]))
        XCTAssertNil(AIAttachmentDisplayLogic.allowedPreviewURL(
            path: allowed.path + "/../outside/secret.txt",
            allowedRoots: [allowed]))
        XCTAssertNil(AIAttachmentDisplayLogic.allowedPreviewURL(
            path: "relative/video.mov", allowedRoots: [allowed]))
        // 白名单目录内的符号链接指向外部，解析后拒绝。
        let link = allowed.appendingPathComponent("link.txt")
        try fm.createSymbolicLink(at: link, withDestinationURL: outsideFile)
        XCTAssertNil(AIAttachmentDisplayLogic.allowedPreviewURL(
            path: link.path, allowedRoots: [allowed]))
    }

    func testOrphanedStoredPaths() {
        XCTAssertEqual(
            AIAttachmentDisplayLogic.orphanedStoredPaths(
                candidates: ["Attachments/a.pdf", "Attachments/b.pdf"],
                retainedPaths: ["Attachments/b.pdf",
                                "Attachments/c.pdf"]),
            ["Attachments/a.pdf"])
        XCTAssertTrue(AIAttachmentDisplayLogic.orphanedStoredPaths(
            candidates: ["Attachments/a.pdf"],
            retainedPaths: ["Attachments/a.pdf"]).isEmpty)
    }

    // MARK: zip + Office XML 文本抽取（stored 与 deflate 两条路径）

    func testOfficeTextExtractionStoredAndDeflate() {
        let documentXML = """
        <?xml version="1.0"?><w:document><w:body>
        <w:p><w:r><w:t>第一段 &amp; 内容</w:t></w:r></w:p>
        <w:p><w:r><w:t>第二段</w:t></w:r></w:p>
        </w:body></w:document>
        """
        let stored = Self.makeZip(entries: [
            (name: "word/document.xml", data: Data(documentXML.utf8), deflate: false),
        ])
        let storedText = AIAttachmentLoader.extractOfficeText(data: stored, ext: "docx")
        XCTAssertTrue(storedText?.contains("第一段 & 内容") == true)
        XCTAssertTrue(storedText?.contains("第二段") == true)

        let sharedStrings = """
        <sst><si><t>单元格一</t></si><si><t>单元格二</t></si></sst>
        """
        let deflated = Self.makeZip(entries: [
            (name: "xl/sharedStrings.xml", data: Data(sharedStrings.utf8), deflate: true),
        ])
        let xlsxText = AIAttachmentLoader.extractOfficeText(data: deflated, ext: "xlsx")
        XCTAssertTrue(xlsxText?.contains("单元格一") == true)
        XCTAssertTrue(xlsxText?.contains("单元格二") == true)
    }

    func testZipAttachmentListsAndExtractsText() {
        let zip = Self.makeZip(entries: [
            (name: "notes/readme.txt", data: Data("压缩包里的文本".utf8), deflate: true),
            (name: "bin/app.bin", data: Data([0x00, 0x01, 0x02, 0xFF]), deflate: false),
        ])
        let att = AIAttachmentLoader.zipAttachment(data: zip, name: "bundle.zip")
        XCTAssertTrue(att.textContent?.contains("notes/readme.txt") == true)
        XCTAssertTrue(att.textContent?.contains("压缩包里的文本") == true)
        XCTAssertTrue(att.note?.contains("抽取其中 1 个文本文件") == true)
    }

    func testLooksLikeTextRejectsBinary() {
        XCTAssertTrue(AIAttachmentLoader.looksLikeText(Data("hello 世界\n".utf8)))
        XCTAssertFalse(AIAttachmentLoader.looksLikeText(Data([0x00, 0x01, 0x02, 0x03])))
        XCTAssertFalse(AIAttachmentLoader.looksLikeText(Data()))
    }

    // MARK: UTF-16 回归（带 BOM 文本含 NUL，不判二进制）

    func testUTF16TextAccepted() {
        var data = Data([0xFF, 0xFE])
        data.append("你好世界".data(using: .utf16LittleEndian)!)
        XCTAssertTrue(AIAttachmentLoader.looksLikeText(data))
        XCTAssertEqual(AIAttachmentLoader.decodeText(data), "你好世界")
    }

    // MARK: 上限

    func testAttachmentLimits() {
        XCTAssertTrue(AIAttachmentLimits.exceedsLimit(
            size: AIAttachmentLimits.maxFileBytes + 1,
            limit: AIAttachmentLimits.maxFileBytes))
        XCTAssertFalse(AIAttachmentLimits.exceedsLimit(
            size: AIAttachmentLimits.maxFileBytes,
            limit: AIAttachmentLimits.maxFileBytes))
        let small = AIAttachment(kind: .image, name: "a.jpg", base64: "aGVsbG8=")
        XCTAssertTrue(AIAttachmentLimits.canAppend(existing: [], new: small))
        let full = Array(repeating: small,
                         count: AIAttachmentLimits.maxAttachmentsPerMessage)
        XCTAssertFalse(AIAttachmentLimits.canAppend(existing: full, new: small))
        let huge = AIAttachment(
            kind: .video, name: "v.mov",
            frameBase64s: [String(repeating: "A",
                                  count: AIAttachmentLimits.maxVisualBase64Chars + 1)])
        XCTAssertFalse(AIAttachmentLimits.canAppend(existing: [], new: huge))
        XCTAssertEqual(AIAttachmentLoader.cappedTranscript(
            String(repeating: "字", count: AIAttachmentLimits.maxTranscriptChars + 10)
        ).count > AIAttachmentLimits.maxTranscriptChars, true)
    }

    // MARK: zip 敏感文件跳过

    func testSensitiveZipEntriesSkipped() {
        for name in [".env", "config/.env.production", "certs/server.pem",
                     "keys/id_rsa", "app/credentials.json", "a/my_secret.txt",
                     "b/passwords.txt", "c/api_token.txt", "d/private.key"] {
            XCTAssertTrue(AIAttachmentLoader.isSensitiveZipEntry(name), name)
        }
        for name in ["readme.txt", "src/main.swift", "docs/report.md"] {
            XCTAssertFalse(AIAttachmentLoader.isSensitiveZipEntry(name), name)
        }
        let zip = Self.makeZip(entries: [
            (name: ".env", data: Data("SECRET_SHOULD_NOT_LEAK=1".utf8), deflate: false),
            (name: "readme.txt", data: Data("正常文本".utf8), deflate: false),
        ])
        let att = AIAttachmentLoader.zipAttachment(data: zip, name: "bundle.zip")
        XCTAssertTrue(att.textContent?.contains(".env") == true)
        XCTAssertFalse(att.textContent?.contains("SECRET_SHOULD_NOT_LEAK") == true)
        XCTAssertTrue(att.textContent?.contains("正常文本") == true)
        XCTAssertTrue(att.note?.contains("已跳过") == true)
    }

    // MARK: xlsx 数值单元格 / pptx 页序

    func testXLSXNumericCellsAndPPTXSlideOrder() {
        let sheet = """
        <worksheet><sheetData><row><c><v>42.5</v></c>\
        <c t="inlineStr"><is><t>标签</t></is></c></row></sheetData></worksheet>
        """
        let xlsx = Self.makeZip(entries: [
            (name: "xl/worksheets/sheet1.xml", data: Data(sheet.utf8), deflate: true),
        ])
        let xlsxText = AIAttachmentLoader.extractOfficeText(data: xlsx, ext: "xlsx")
        XCTAssertTrue(xlsxText?.contains("42.5") == true)
        XCTAssertTrue(xlsxText?.contains("标签") == true)

        func slide(_ text: String) -> Data {
            Data("<p:sld><a:t>\(text)</a:t></p:sld>".utf8)
        }
        let pptx = Self.makeZip(entries: [
            (name: "ppt/slides/slide10.xml", data: slide("第十页"), deflate: false),
            (name: "ppt/slides/slide2.xml", data: slide("第二页"), deflate: false),
            (name: "ppt/slides/slide1.xml", data: slide("第一页"), deflate: false),
        ])
        let pptxText = AIAttachmentLoader.extractOfficeText(data: pptx, ext: "pptx") ?? ""
        let first = pptxText.range(of: "第一页")!.lowerBound
        let second = pptxText.range(of: "第二页")!.lowerBound
        let tenth = pptxText.range(of: "第十页")!.lowerBound
        XCTAssertTrue(first < second && second < tenth)
    }

    // MARK: EPUB spine 顺序 / 实体标签 / 截断 / 损坏

    func testEPUBSpineOrderEntitiesAndTags() {
        let container = """
        <?xml version="1.0"?><container><rootfiles>
        <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
        </rootfiles></container>
        """
        let opf = """
        <package><manifest>
        <item id="c2" href="Text/ch2.xhtml" media-type="application/xhtml+xml"/>
        <item id="c1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/>
        <item id="css" href="style.css" media-type="text/css"/>
        </manifest><spine>
        <itemref idref="c1"/><itemref idref="c2"/>
        </spine></package>
        """
        let ch1 = """
        <html><head><title>标题不应出现</title><style>p{}</style></head>
        <body><h1>第一章</h1><p>斗气 &amp; 大陆&nbsp;开始</p>
        <script>var x=1;</script><p>第二段&#12290;</p></body></html>
        """
        let ch2 = "<html><body><p>第二章内容</p></body></html>"
        // zip 内故意 ch2 在 ch1 前，spine 顺序应纠正
        let epub = Self.makeZip(entries: [
            (name: "mimetype", data: Data("application/epub+zip".utf8), deflate: false),
            (name: "OEBPS/Text/ch2.xhtml", data: Data(ch2.utf8), deflate: true),
            (name: "META-INF/container.xml", data: Data(container.utf8), deflate: true),
            (name: "OEBPS/content.opf", data: Data(opf.utf8), deflate: true),
            (name: "OEBPS/Text/ch1.xhtml", data: Data(ch1.utf8), deflate: true),
        ])
        let text = AIAttachmentLoader.extractEPUBText(data: epub) ?? ""
        let first = text.range(of: "第一章")!.lowerBound
        let second = text.range(of: "第二章内容")!.lowerBound
        XCTAssertTrue(first < second)
        XCTAssertTrue(text.contains("斗气 & 大陆 开始"))
        XCTAssertTrue(text.contains("第二段。"))
        XCTAssertFalse(text.contains("标题不应出现"))
        XCTAssertFalse(text.contains("var x"))
        let att = AIAttachmentLoader.epubAttachment(data: epub, name: "book.epub")
        XCTAssertTrue(att.textContent?.contains("第一章") == true)
        XCTAssertTrue(att.note?.contains("章节顺序") == true)
    }

    func testHTMLToTextStripsMultilineHeadScriptStyle() {
        let html = """
        <html>
        <head>
        <title>多行标题不应出现</title>
        </head>
        <body>
        <style>
        p { color: red; }
        .x { display: none; }
        </style>
        <p>正文保留</p>
        <script type="text/javascript">
        var secret = 1;
        console.log(secret);
        </script>
        <p>末段保留</p>
        </body>
        </html>
        """
        let text = AIAttachmentLoader.htmlToText(html)
        XCTAssertTrue(text.contains("正文保留"))
        XCTAssertTrue(text.contains("末段保留"))
        XCTAssertFalse(text.contains("多行标题不应出现"))
        XCTAssertFalse(text.contains("color: red"))
        XCTAssertFalse(text.contains("display: none"))
        XCTAssertFalse(text.contains("var secret"))
        XCTAssertFalse(text.contains("console.log"))
    }

    func testEPUBFallbackTruncationAndCorrupt() {
        // 无 container/OPF：按文件名序抽 xhtml
        let noSpine = Self.makeZip(entries: [
            (name: "b.xhtml", data: Data("<p>乙章</p>".utf8), deflate: false),
            (name: "a.xhtml", data: Data("<p>甲章</p>".utf8), deflate: false),
        ])
        let fallback = AIAttachmentLoader.extractEPUBText(data: noSpine) ?? ""
        XCTAssertTrue(fallback.range(of: "甲章")!.lowerBound
                      < fallback.range(of: "乙章")!.lowerBound)
        // 超长截断到文本上限
        let longChapter = "<p>" + String(repeating: "字",
            count: AIAttachmentLimits.maxTextChars + 5_000) + "</p>"
        let longEPUB = Self.makeZip(entries: [
            (name: "a.xhtml", data: Data(longChapter.utf8), deflate: true),
        ])
        let longText = AIAttachmentLoader.extractEPUBText(data: longEPUB) ?? ""
        XCTAssertLessThanOrEqual(longText.count,
                                 AIAttachmentLimits.maxTextChars)
        // 损坏包明说不伪造
        let corrupt = AIAttachmentLoader.epubAttachment(
            data: Data([0x00, 0x01, 0x02]), name: "broken.epub")
        XCTAssertNil(corrupt.textContent)
        XCTAssertTrue(corrupt.note?.contains("无法识别") == true)
        // href 解析：相对目录、锚点、百分号、.. 段
        XCTAssertEqual(AIAttachmentLoader.epubResolvedPath(
            opfPath: "OEBPS/content.opf", href: "Text/ch%201.xhtml#top"),
            "OEBPS/Text/ch 1.xhtml")
        XCTAssertEqual(AIAttachmentLoader.epubResolvedPath(
            opfPath: "OEBPS/content.opf", href: "../shared/ch.xhtml"),
            "shared/ch.xhtml")
    }

    func testEPUBMultilineBlocksPartialCountAndDedup() {
        // 多行 head/script/style 整块去除不漏入正文
        let multiline = """
        <html><head>
        <title>多行标题不应出现</title>
        <style>
        p { color: red; }
        </style>
        </head><body>
        <script>
        var leaked = 1;
        console.log(leaked);
        </script>
        <p>正文保留</p>
        </body></html>
        """
        let converted = AIAttachmentLoader.htmlToText(multiline)
        XCTAssertTrue(converted.contains("正文保留"))
        XCTAssertFalse(converted.contains("多行标题"))
        XCTAssertFalse(converted.contains("color"))
        XCTAssertFalse(converted.contains("leaked"))
        // 大章输入截断：输出受 limit 约束，未闭合 script 尾不漏
        let huge = "<p>" + String(repeating: "字", count: 500_000)
            + "</p><script>" + String(repeating: "x", count: 500_000)
        let capped = AIAttachmentLoader.htmlToText(huge, limit: 1_000)
        XCTAssertLessThanOrEqual(capped.count, 1_001)
        XCTAssertFalse(capped.contains("x"))
        // 部分抽取计数：spine 重复去重、缺失章计数、note 明说
        let container = """
        <?xml version="1.0"?><container><rootfiles>
        <rootfile full-path="content.opf"/>
        </rootfiles></container>
        """
        let opf = """
        <package><manifest>
        <item id="c1" href="ch1.xhtml"/>
        <item id="gone" href="gone.xhtml"/>
        </manifest><spine>
        <itemref idref="c1"/><itemref idref="c1"/>
        <itemref idref="gone"/>
        </spine></package>
        """
        let epub = Self.makeZip(entries: [
            (name: "META-INF/container.xml",
             data: Data(container.utf8), deflate: true),
            (name: "content.opf", data: Data(opf.utf8), deflate: true),
            (name: "ch1.xhtml",
             data: Data("<p>唯一章节</p>".utf8), deflate: true),
        ])
        let extraction = AIAttachmentLoader.extractEPUB(data: epub)
        XCTAssertEqual(extraction?.extractedChapters, 1)
        XCTAssertEqual(extraction?.totalChapters, 2)
        XCTAssertEqual(extraction?.skippedMissing, 1)
        XCTAssertEqual(extraction?.text, "唯一章节")
        let att = AIAttachmentLoader.epubAttachment(
            data: epub, name: "partial.epub")
        XCTAssertTrue(att.note?.contains("1/2 章") == true)
        XCTAssertTrue(att.note?.contains("跳过 1 章") == true)
        XCTAssertTrue(att.note?.contains("缺失 1") == true)
        // 去重保序纯函数
        XCTAssertEqual(AIAttachmentLoader.dedupedChapterPaths(
            ["a", "b", "a", "c", "b"]), ["a", "b", "c"])
    }

    func testEPUBManyEntriesAndFailureReasons() {
        // 大部头小说：条目超旧上限 2000 不整本失败，
        // 图片等非文本条目不影响 spine 正文抽取
        var entries: [(name: String, data: Data, deflate: Bool)] = [
            (name: "META-INF/container.xml",
             data: Data("<container><rootfiles><rootfile full-path=\"content.opf\"/></rootfiles></container>".utf8),
             deflate: true),
            (name: "content.opf",
             data: Data("<package><manifest><item id=\"c1\" href=\"ch1.xhtml\"/></manifest><spine><itemref idref=\"c1\"/></spine></package>".utf8),
             deflate: true),
            (name: "ch1.xhtml",
             data: Data("<p>大书正文</p>".utf8), deflate: true),
        ]
        for i in 0..<3_000 {
            entries.append((name: "images/\(i).jpg",
                            data: Data([0xFF, 0xD8]), deflate: false))
        }
        let epub = Self.makeZip(entries: entries)
        let att = AIAttachmentLoader.epubAttachment(
            data: epub, name: "novel.epub")
        XCTAssertTrue(att.textContent?.contains("大书正文") == true)
        XCTAssertTrue(att.note?.contains("1/1 章") == true)
        // 失败原因细分：非 zip 明说损坏，不笼统
        let broken = AIAttachmentLoader.epubAttachment(
            data: Data(repeating: 0x41, count: 100), name: "x.epub")
        XCTAssertTrue(broken.note?.contains("不是有效的 EPUB") == true)
        XCTAssertEqual(AIAttachmentLimits.maxZipEntries, 20_000)
        // 扫描上限收紧：正文 60k，25MB 钳住稀疏大书总输入
        XCTAssertEqual(AIAttachmentLimits.maxEPUBScannedBytes, 25_000_000)
    }

    /// 改中央目录中某条目的加密标志/虚报解压大小（测试构造）。
    private static func patchCentralEntry(_ epub: Data, name: String,
                                          encrypted: Bool = false,
                                          fakeUncompressed: UInt32? = nil)
        -> Data {
        var data = epub
        guard let range = data.range(of: Data(name.utf8),
                                     options: .backwards)
        else { return data }
        let header = range.lowerBound - 46
        if encrypted {
            data[header + 8] |= 0x01
        }
        if let fakeUncompressed {
            for i in 0..<4 {
                data[header + 24 + i] =
                    UInt8((fakeUncompressed >> UInt32(i * 8)) & 0xFF)
            }
        }
        return data
    }

    func testEPUBOverLimitFirstChapterAndEncryptedEntries() {
        let container = "<container><rootfiles><rootfile full-path=\"content.opf\"/></rootfiles></container>"
        let opf = """
        <package><manifest>
        <item id="c1" href="ch1.xhtml"/>
        <item id="c2" href="ch2.xhtml"/>
        <item id="f" href="font.ttf"/>
        </manifest><spine>
        <itemref idref="c1"/><itemref idref="c2"/>
        </spine></package>
        """
        let base = Self.makeZip(entries: [
            (name: "META-INF/container.xml",
             data: Data(container.utf8), deflate: true),
            (name: "content.opf", data: Data(opf.utf8), deflate: true),
            (name: "ch1.xhtml",
             data: Data("<p>第一章</p>".utf8), deflate: true),
            (name: "ch2.xhtml",
             data: Data("<p>第二章正文</p>".utf8), deflate: true),
            (name: "font.ttf", data: Data([0, 1, 2]), deflate: false),
        ])
        // 首章目录虚报 200MB 超扫描上限：只跳单章，后续小章照抽
        let fake = Self.patchCentralEntry(
            base, name: "ch1.xhtml", fakeUncompressed: 200_000_000)
        let fakeExtraction = AIAttachmentLoader.extractEPUB(data: fake)
        XCTAssertEqual(fakeExtraction?.extractedChapters, 1)
        XCTAssertEqual(fakeExtraction?.skippedOverLimit, 1)
        XCTAssertTrue(fakeExtraction?.text.contains("第二章正文") == true)
        // DRM 只加密字体：正文明文照抽，不整本失败
        let fontEncrypted = Self.patchCentralEntry(
            base, name: "font.ttf", encrypted: true)
        let fontAtt = AIAttachmentLoader.epubAttachment(
            data: fontEncrypted, name: "drm.epub")
        XCTAssertTrue(fontAtt.textContent?.contains("第一章") == true)
        XCTAssertTrue(fontAtt.note?.contains("2/2 章") == true)
        // 一章加密一章明文：跳加密章，note 明说
        let chapterEncrypted = Self.patchCentralEntry(
            base, name: "ch1.xhtml", encrypted: true)
        let chapterAtt = AIAttachmentLoader.epubAttachment(
            data: chapterEncrypted, name: "drm2.epub")
        XCTAssertTrue(chapterAtt.textContent?.contains("第二章正文") == true)
        XCTAssertTrue(chapterAtt.note?.contains("1/2 章") == true)
        XCTAssertTrue(chapterAtt.note?.contains("加密未抽 1") == true)
        // spine 全加密才整本无正文
        var allEncrypted = Self.patchCentralEntry(
            base, name: "ch1.xhtml", encrypted: true)
        allEncrypted = Self.patchCentralEntry(
            allEncrypted, name: "ch2.xhtml", encrypted: true)
        XCTAssertNil(AIAttachmentLoader.extractEPUB(data: allEncrypted))
        // zip/Office 同理不整包拒：加密文本跳过、明文照抽
        let zipBase = Self.makeZip(entries: [
            (name: "a.txt", data: Data("明文内容".utf8), deflate: false),
            (name: "b.txt", data: Data("加密内容".utf8), deflate: false),
        ])
        let zipEncrypted = Self.patchCentralEntry(
            zipBase, name: "b.txt", encrypted: true)
        let zipAtt = AIAttachmentLoader.zipAttachment(
            data: zipEncrypted, name: "x.zip")
        XCTAssertTrue(zipAtt.textContent?.contains("明文内容") == true)
        XCTAssertFalse(zipAtt.textContent?.contains("加密内容") == true)
        XCTAssertTrue(zipAtt.note?.contains("1 个加密文件已跳过") == true)
        let xlsxBase = Self.makeZip(entries: [
            (name: "xl/sharedStrings.xml",
             data: Data("<sst><si><t>共享文本</t></si></sst>".utf8),
             deflate: true),
            (name: "xl/worksheets/sheet1.xml",
             data: Data("<worksheet><sheetData><row><c><v>42</v></c></row></sheetData></worksheet>".utf8),
             deflate: true),
        ])
        let xlsxEncrypted = Self.patchCentralEntry(
            xlsxBase, name: "xl/worksheets/sheet1.xml", encrypted: true)
        let office = AIAttachmentLoader.extractOffice(
            data: xlsxEncrypted, ext: "xlsx")
        XCTAssertTrue(office?.text.contains("共享文本") == true)
        XCTAssertEqual(office?.skippedEncrypted, 1)
    }

    // MARK: 视频海报保底 / 进度 / 转写失败分类

    func testVideoPosterAndProgressLogic() {
        XCTAssertTrue(AIAttachmentDisplayLogic.shouldShowVideoPoster(
            isReady: false, hasPoster: true))
        XCTAssertFalse(AIAttachmentDisplayLogic.shouldShowVideoPoster(
            isReady: true, hasPoster: true))
        XCTAssertFalse(AIAttachmentDisplayLogic.shouldShowVideoPoster(
            isReady: false, hasPoster: false))
        XCTAssertEqual(AIAttachmentDisplayLogic.videoProgress(
            currentSeconds: 5, durationSeconds: 20), 0.25)
        XCTAssertEqual(AIAttachmentDisplayLogic.videoProgress(
            currentSeconds: 30, durationSeconds: 20), 1)
        XCTAssertEqual(AIAttachmentDisplayLogic.videoProgress(
            currentSeconds: 5, durationSeconds: 0), 0)
        XCTAssertEqual(AIAttachmentLoader.transcriptionFailureReason(
            domain: "AssistantErrorDomain", code: 1110), "未识别到语音内容")
        XCTAssertTrue(AIAttachmentLoader.transcriptionFailureReason(
            domain: "kLSRErrorDomain", code: 203).contains("203"))
        // seek 海报守卫：未就绪未播放开头才 seek；已播放/
        // 已就绪不拉回开头
        XCTAssertTrue(AIAttachmentDisplayLogic.shouldSeekForPoster(
            isReady: false, isPlaying: false, currentSeconds: 0))
        XCTAssertFalse(AIAttachmentDisplayLogic.shouldSeekForPoster(
            isReady: false, isPlaying: true, currentSeconds: 0))
        XCTAssertFalse(AIAttachmentDisplayLogic.shouldSeekForPoster(
            isReady: false, isPlaying: false, currentSeconds: 5))
        XCTAssertFalse(AIAttachmentDisplayLogic.shouldSeekForPoster(
            isReady: true, isPlaying: false, currentSeconds: 0))
        // 撤海报守卫：seek 成功+代次未变+同一播放器才撤；
        // 失败保留海报，旧 completion 不串扰
        XCTAssertTrue(AIAttachmentDisplayLogic.shouldRevealPoster(
            seekFinished: true, generationMatches: true,
            samePlayer: true))
        XCTAssertFalse(AIAttachmentDisplayLogic.shouldRevealPoster(
            seekFinished: false, generationMatches: true,
            samePlayer: true))
        XCTAssertFalse(AIAttachmentDisplayLogic.shouldRevealPoster(
            seekFinished: true, generationMatches: false,
            samePlayer: true))
        XCTAssertFalse(AIAttachmentDisplayLogic.shouldRevealPoster(
            seekFinished: true, generationMatches: true,
            samePlayer: false))
    }

    // MARK: 测试用最小 zip 构造（CRC 置 0，读取器不校验 CRC）

    private static func makeZip(
        entries: [(name: String, data: Data, deflate: Bool)]
    ) -> Data {
        var out = Data()
        var central = Data()
        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let payload = entry.deflate ? deflate(entry.data) : entry.data
            let method: UInt16 = entry.deflate ? 8 : 0
            let localOffset = out.count

            out.appendUInt32(0x0403_4b50)
            out.appendUInt16(20)              // version needed
            out.appendUInt16(0x0800)          // UTF-8 flag
            out.appendUInt16(method)
            out.appendUInt16(0); out.appendUInt16(0) // time/date
            out.appendUInt32(0)               // crc
            out.appendUInt32(UInt32(payload.count))
            out.appendUInt32(UInt32(entry.data.count))
            out.appendUInt16(UInt16(nameData.count))
            out.appendUInt16(0)               // extra
            out.append(nameData)
            out.append(payload)

            central.appendUInt32(0x0201_4b50)
            central.appendUInt16(20); central.appendUInt16(20)
            central.appendUInt16(0x0800)
            central.appendUInt16(method)
            central.appendUInt16(0); central.appendUInt16(0)
            central.appendUInt32(0)
            central.appendUInt32(UInt32(payload.count))
            central.appendUInt32(UInt32(entry.data.count))
            central.appendUInt16(UInt16(nameData.count))
            central.appendUInt16(0); central.appendUInt16(0); central.appendUInt16(0)
            central.appendUInt16(0)
            central.appendUInt32(0)
            central.appendUInt32(UInt32(localOffset))
            central.append(nameData)
        }
        let centralOffset = out.count
        out.append(central)
        out.appendUInt32(0x0605_4b50)
        out.appendUInt16(0); out.appendUInt16(0)
        out.appendUInt16(UInt16(entries.count))
        out.appendUInt16(UInt16(entries.count))
        out.appendUInt32(UInt32(central.count))
        out.appendUInt32(UInt32(centralOffset))
        out.appendUInt16(0)
        return out
    }

    private static func deflate(_ data: Data) -> Data {
        var destination = Data(count: data.count + 1024)
        let written = destination.withUnsafeMutableBytes { dst -> Int in
            data.withUnsafeBytes { src -> Int in
                guard let dstBase = dst.baseAddress?.assumingMemoryBound(to: UInt8.self),
                      let srcBase = src.baseAddress?.assumingMemoryBound(to: UInt8.self)
                else { return 0 }
                return compression_encode_buffer(
                    dstBase, data.count + 1024, srcBase, data.count,
                    nil, COMPRESSION_ZLIB)
            }
        }
        return destination.prefix(written)
    }
    // MARK: PDF 版面重排

    private func box(_ character: Character, x: Double, y: Double,
                     width: Double = 10, height: Double = 10) -> AIAttachmentLoader.PDFTextLayout.CharBox {
        AIAttachmentLoader.PDFTextLayout.CharBox(character: character, x: x, y: y,
                              width: width, height: height)
    }

    func testPDFLayoutMergesVerticalSingleCharacters() {
        // page.string 会拆成竖排单字的标签：同行逐字定位、输入乱序
        let boxes = [box("票", x: 30, y: 700), box("发", x: 10, y: 700),
                     box("电", x: 20, y: 701), box("子", x: 40, y: 699)]
        XCTAssertEqual(AIAttachmentLoader.PDFTextLayout.layoutText(boxes: boxes), "发电票子")
    }

    func testPDFLayoutKeepsNormalParagraphLines() {
        var boxes: [AIAttachmentLoader.PDFTextLayout.CharBox] = []
        for (index, character) in "Hello world".enumerated() where character != " " {
            boxes.append(box(character, x: Double(index) * 6, y: 700, width: 5))
        }
        for (index, character) in "第二行".enumerated() {
            boxes.append(box(character, x: Double(index) * 10, y: 680))
        }
        XCTAssertEqual(AIAttachmentLoader.PDFTextLayout.layoutText(boxes: boxes),
                       "Hello world\n第二行")
    }

    func testPDFLayoutTableRowColumnOrder() {
        // 表格两行两列，列间大间距双空格分隔，行序自上而下
        let boxes = [
            box("额", x: 210, y: 660), box("金", x: 200, y: 660),
            box("称", x: 20, y: 660), box("名", x: 10, y: 660),
            box("0", x: 200, y: 640), box("品", x: 10, y: 640),
        ]
        XCTAssertEqual(AIAttachmentLoader.PDFTextLayout.layoutText(boxes: boxes),
                       "名称  金额\n品  0")
    }

    func testPDFTidyMergesSingleCharLinesAndCollapsesBlanks() {
        let raw = "发\n票\n代\n码\n\n\n\n金额  100\n\n备注说明"
        XCTAssertEqual(AIAttachmentLoader.PDFTextLayout.tidy(raw), "发票代码\n\n金额 100\n\n备注说明")
    }

    func testPDFTidyKeepsNormalParagraph() {
        let raw = "第一段文字内容。\n第二行继续。\n\n新段落。"
        XCTAssertEqual(AIAttachmentLoader.PDFTextLayout.tidy(raw), raw)
    }

    func testPDFTwoColumnDetectionFallsBack() {
        // 双栏：多行左右各长文本段，逐行重排会交错
        var boxes: [PDFTextLayout.CharBox] = []
        for row in 0..<6 {
            let y = 700 - Double(row) * 20
            for index in 0..<12 {
                boxes.append(box("左", x: Double(index) * 10, y: y))
                boxes.append(box("右", x: 300 + Double(index) * 10, y: y))
            }
        }
        XCTAssertTrue(PDFTextLayout.isTwoColumn(boxes: boxes))
        XCTAssertNil(PDFTextLayout.layoutTextIfSingleColumn(boxes: boxes))
        // 表格短单元格不算双栏，版面重排保留
        let table = [
            box("额", x: 210, y: 660), box("金", x: 200, y: 660),
            box("称", x: 20, y: 660), box("名", x: 10, y: 660),
            box("0", x: 200, y: 640), box("品", x: 10, y: 640),
            box("1", x: 200, y: 620), box("类", x: 10, y: 620),
            box("2", x: 200, y: 600), box("项", x: 10, y: 600),
        ]
        XCTAssertFalse(PDFTextLayout.isTwoColumn(boxes: table))
        XCTAssertNotNil(PDFTextLayout.layoutTextIfSingleColumn(
            boxes: table))
    }

}

private extension Data {
    mutating func appendUInt16(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
    }
    mutating func appendUInt32(_ value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 24) & 0xFF))
    }
}

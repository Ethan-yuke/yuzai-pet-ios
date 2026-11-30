import Foundation
import UIKit

enum BriefingScope: String, CaseIterable, Identifiable {
    case today = "TODAY"
    case week = "WEEK"
    case month = "MONTH"
    case archive = "ARCHIVE"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .today: return "今日"
        case .week: return "本周"
        case .month: return "本月"
        case .archive: return "往期"
        }
    }
}

enum MemoryCategory: String, CaseIterable, Codable, Identifiable {
    case preference = "PREFERENCE"
    case habit = "HABIT"
    case promise = "PROMISE"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .preference: return "偏好"
        case .habit: return "习惯与常用"
        case .promise: return "约定"
        }
    }
    var sheetTitle: String {
        switch self {
        case .preference: return "个人偏好"
        case .habit: return "习惯与常用"
        case .promise: return "彼此约定"
        }
    }
}

struct MemoryChatMessage: Identifiable, Codable, Equatable {
    var id: String = "msg_\(UUID().uuidString.prefix(8).lowercased())"
    var role: String // "user" | "assistant"
    var text: String
    var createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    var imageId: String? = nil
    var sourceTag: String? = nil
    var badgeText: String? = nil
    var badgeTargetView: String? = nil // "MEMORY" | "DIARY" | "DIARY_DETAIL"
    var badgeDiaryId: String? = nil
}

struct MemoryDiaryFolder: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var builtIn: Bool = false
}

struct MemoryDiaryEntry: Identifiable, Codable, Equatable {
    var id: String = "diary_\(UUID().uuidString.prefix(8).lowercased())"
    var folderId: String = MemoryBookStore.folderIdeas
    var title: String
    var content: String
    var createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    var updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    var pinned: Bool = false
    var starred: Bool = false
    var aiReadable: Bool = false
    var imageId: String? = nil
    var imageSizeKb: Int = 0
    var sourceApp: String? = nil
}

struct MemoryBriefingItem: Identifiable, Codable, Equatable {
    var id: String = "brief_\(UUID().uuidString.prefix(8).lowercased())"
    var text: String
    var dateKey: String = MemoryBookStore.todayDateKey()
    var done: Bool = false
    var createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    var sourceDiaryId: String? = nil
    var sourceApp: String? = nil
}

struct MemoryLongTermItem: Identifiable, Codable, Equatable {
    var id: String = "ltm_\(UUID().uuidString.prefix(8).lowercased())"
    var category: MemoryCategory = .preference
    var text: String
    var createdAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
}

struct MemoryStorageStats: Equatable {
    var textBytes: Int64 = 0
    var imageBytes: Int64 = 0
    var imageCount: Int = 0
}

struct MemoryAiExtraction {
    let cleanReply: String
    let newBriefings: [String]
    let newMemories: [(MemoryCategory, String)]
    let newDiary: (String, String)?
}

struct MemoryBookState: Equatable {
    var messages: [MemoryChatMessage] = []
    var folders: [MemoryDiaryFolder] = MemoryBookStore.defaultFolders
    var diaries: [MemoryDiaryEntry] = []
    var briefings: [MemoryBriefingItem] = []
    var longTermMemories: [MemoryLongTermItem] = []
    var prefSheet: String = ""
    var habitSheet: String = ""
    var promiseSheet: String = ""
    var memoryUpdatedAtMs: Int64 = 0
    var darkThemeOverride: Bool? = nil

    func sheet(for category: MemoryCategory) -> String {
        switch category {
        case .preference: return prefSheet
        case .habit: return habitSheet
        case .promise: return promiseSheet
        }
    }

    func withSheet(_ category: MemoryCategory, content: String, nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> MemoryBookState {
        var copy = self
        switch category {
        case .preference: copy.prefSheet = content
        case .habit: copy.habitSheet = content
        case .promise: copy.promiseSheet = content
        }
        copy.memoryUpdatedAtMs = nowMs
        return copy
    }

    func totalMemoryEntryCount() -> Int {
        MemoryBookStore.countSheetEntries(prefSheet)
            + MemoryBookStore.countSheetEntries(habitSheet)
            + MemoryBookStore.countSheetEntries(promiseSheet)
    }

    var latestMemoryHighlight: String? {
        if let pinned = diaries.first(where: { $0.pinned }) {
            return "置顶：\(pinned.title)"
        }
        if let pending = briefings.last(where: { !$0.done }) {
            return "待办：\(pending.text)"
        }
        if let line = MemoryBookStore.extractSheetLines(prefSheet).first {
            return "记得：\(line)"
        }
        if let line = MemoryBookStore.extractSheetLines(habitSheet).first {
            return "习惯：\(line)"
        }
        return nil
    }
}

/// 1:1 Android-compatible MemoryBook repository (`Documents/memory_book/memory_book_v1.json` + `images/*.webp`).
final class MemoryBookStore {
    static let shared = MemoryBookStore()

    static let folderCaptures = "captures"
    static let folderIdeas = "ideas"
    static let folderWork = "work"
    static let folderMood = "mood"

    static let fileName = "memory_book_v1.json"
    static let imagesDirName = "images"
    static let maxMessages = 160
    static let maxDiaries = 600
    static let maxBriefings = 400
    static let maxImageLongSide: CGFloat = 1600

    static let defaultFolders: [MemoryDiaryFolder] = [
        MemoryDiaryFolder(id: folderCaptures, name: "随屏摘录", builtIn: true),
        MemoryDiaryFolder(id: folderIdeas, name: "灵感碎片", builtIn: true),
        MemoryDiaryFolder(id: folderWork, name: "工作记录", builtIn: true),
        MemoryDiaryFolder(id: folderMood, name: "情绪树洞", builtIn: true),
    ]

    private let fm = FileManager.default
    private let lock = NSLock()

    private static let leadingNumberRegex = try! NSRegularExpression(pattern: #"^\s*\d+[.、)）]\s*"#)
    private static let tagBriefing = try! NSRegularExpression(pattern: #"\[BRIEFING:([^\]]{2,120})\]"#, options: [.caseInsensitive])
    private static let tagPref = try! NSRegularExpression(pattern: #"\[REMEMBER_PREF:([^\]]{2,120})\]"#, options: [.caseInsensitive])
    private static let tagHabit = try! NSRegularExpression(pattern: #"\[REMEMBER_HABIT:([^\]]{2,120})\]"#, options: [.caseInsensitive])
    private static let tagPromise = try! NSRegularExpression(pattern: #"\[REMEMBER_PROMISE:([^\]]{2,120})\]"#, options: [.caseInsensitive])
    private static let tagGenericRemember = try! NSRegularExpression(pattern: #"\[REMEMBER:([^\]]{2,120})\]"#, options: [.caseInsensitive])
    private static let tagDiary = try! NSRegularExpression(pattern: #"\[DIARY:([^|\]]{1,48})\|([^\]]{2,900})\]"#, options: [.caseInsensitive])

    private init() {}

    // MARK: - Directories & Paths

    private var baseDir: URL {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("memory_book", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private var imagesDir: URL {
        let dir = baseDir.appendingPathComponent(Self.imagesDirName, isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private var storageFile: URL {
        baseDir.appendingPathComponent(Self.fileName)
    }

    func imageURL(for imageId: String) -> URL {
        imagesDir.appendingPathComponent("\(imageId).webp")
    }

    func loadImage(imageId: String) -> UIImage? {
        let url = imageURL(for: imageId)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    // MARK: - Formatting & Sheet Helpers

    static func todayDateKey(nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> String {
        dateKey(of: nowMs)
    }

    static func dateKey(of ms: Int64) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: Date(timeIntervalSince1970: Double(ms) / 1000.0))
    }

    static func formatShortTime(_ ms: Int64) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "HH:mm"
        return df.string(from: Date(timeIntervalSince1970: Double(ms) / 1000.0))
    }

    static func formatDateLabel(_ ms: Int64) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "MM/dd HH:mm"
        return df.string(from: Date(timeIntervalSince1970: Double(ms) / 1000.0))
    }

    static func formatStorageBytes(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 KB" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024.0 {
            return String(format: "%.0f KB", max(1.0, kb))
        }
        return String(format: "%.2f MB", kb / 1024.0)
    }

    static func countSheetEntries(_ sheet: String) -> Int {
        sheet.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.count
    }

    static func extractSheetLines(_ sheet: String) -> [String] {
        sheet.split(whereSeparator: \.isNewline).compactMap { raw in
            let s = stripLeadingNumber(String(raw).trimmingCharacters(in: .whitespaces))
            return s.isEmpty ? nil : s
        }
    }

    static func stripLeadingNumber(_ line: String) -> String {
        let ns = line as NSString
        let range = NSRange(location: 0, length: ns.length)
        return leadingNumberRegex.stringByReplacingMatches(in: line, range: range, withTemplate: "").trimmingCharacters(in: .whitespaces)
    }

    static func appendToMemorySheet(_ sheet: String, entry: String) -> String {
        let clean = stripLeadingNumber(entry.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !clean.isEmpty else { return sheet }
        let existing = extractSheetLines(sheet)
        if existing.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) {
            return renumberSheetLines(existing)
        }
        return renumberSheetLines(existing + [clean])
    }

    static func renumberSheetLines(_ lines: [String]) -> String {
        var seen = Set<String>()
        var clean: [String] = []
        for raw in lines {
            let item = stripLeadingNumber(raw.trimmingCharacters(in: .whitespacesAndNewlines))
            guard !item.isEmpty else { continue }
            let key = item.lowercased()
            if seen.insert(key).inserted {
                clean.append(item)
            }
        }
        return clean.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
    }

    static func classifyBriefingScope(dateKey: String, now: Date = Date()) -> BriefingScope {
        let today = todayDateKey(nowMs: Int64(now.timeIntervalSince1970 * 1000))
        if dateKey == today { return .today }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        guard let d = df.date(from: dateKey) else { return .archive }
        let diffDays = Int(now.timeIntervalSince(d) / 86400.0)
        if (0...6).contains(diffDays) { return .week }
        let cal = Calendar.current
        if cal.component(.year, from: now) == cal.component(.year, from: d),
           cal.component(.month, from: now) == cal.component(.month, from: d) {
            return .month
        }
        return .archive
    }

    // MARK: - Single-File Shared Image Store & Ref-Count GC

    /// Compresses UIImage to <= 1600px long side and stores under `images/img_xxx.webp`
    /// (JPEG bytes decode natively on both iOS UIImage and Android BitmapFactory regardless of extension).
    func saveImage(_ image: UIImage) -> (imageId: String, sizeKb: Int)? {
        let scaled = resizeImage(image, maxLongSide: Self.maxImageLongSide)
        guard let data = scaled.jpegData(compressionQuality: 0.82) else { return nil }
        let imageId = "img_\(UUID().uuidString.prefix(8).lowercased())"
        let target = imageURL(for: imageId)
        do {
            try data.write(to: target, options: .atomic)
            let kb = max(1, (data.count + 1023) / 1024)
            return (imageId, kb)
        } catch {
            return nil
        }
    }

    func encodeImageAsJpegBase64ForAi(imageId: String) -> String? {
        guard let img = loadImage(imageId: imageId) else { return nil }
        let scaled = resizeImage(img, maxLongSide: 1024)
        guard let data = scaled.jpegData(compressionQuality: 0.78) else { return nil }
        return data.base64EncodedString()
    }

    func resizeImage(_ image: UIImage, maxLongSide: CGFloat) -> UIImage {
        let maxDim = max(image.size.width, image.size.height)
        guard maxDim > maxLongSide, maxDim > 0 else { return image }
        let ratio = maxLongSide / maxDim
        let newSize = CGSize(width: max(1, floor(image.size.width * ratio)), height: max(1, floor(image.size.height * ratio)))
        let renderer = UIGraphicsImageRenderer(size: newSize)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }

    func computeStorageStats() -> MemoryStorageStats {
        lock.lock()
        defer { lock.unlock() }
        let jsonSize = (try? fm.attributesOfItem(atPath: storageFile.path)[.size] as? NSNumber)?.int64Value ?? 0
        let files = (try? fm.contentsOfDirectory(at: imagesDir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        var imgBytes: Int64 = 0
        var count = 0
        for f in files where f.pathExtension.lowercased() == "webp" || f.pathExtension.lowercased() == "jpg" {
            if let sz = (try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) {
                imgBytes += Int64(sz)
                count += 1
            }
        }
        return MemoryStorageStats(textBytes: jsonSize, imageBytes: imgBytes, imageCount: count)
    }

    private func gcUnusedImagesLocked(state: MemoryBookState) {
        var referenced = Set<String>()
        for m in state.messages {
            if let id = m.imageId, !id.isEmpty { referenced.insert(id) }
        }
        for d in state.diaries {
            if let id = d.imageId, !id.isEmpty { referenced.insert(id) }
        }
        let files = (try? fm.contentsOfDirectory(at: imagesDir, includingPropertiesForKeys: nil)) ?? []
        for f in files {
            let name = f.lastPathComponent
            if name.hasSuffix(".webp") {
                let id = String(name.dropLast(5))
                if !referenced.contains(id) {
                    try? fm.removeItem(at: f)
                }
            }
        }
    }

    // MARK: - Load / Save / Screen Capture Atomic Bundle

    func load() -> MemoryBookState {
        lock.lock()
        defer { lock.unlock() }
        if fm.fileExists(atPath: storageFile.path),
           let raw = try? String(contentsOf: storageFile, encoding: .utf8),
           let decoded = try? decodeState(raw) {
            return decoded
        }
        let initial = MemoryBookState(
            messages: [
                MemoryChatMessage(
                    id: "welcome_0",
                    role: "assistant",
                    text: "你好，这里是你的本地「记忆本」。平时可以直接和我聊天、发图总结、开启画中画悬浮陪伴，或用 iOS 快捷指令一键把小红书/任意页面随屏摘录进来；手写日记默认仅自己可见。"
                )
            ],
            folders: Self.defaultFolders
        )
        saveLocked(initial)
        return initial
    }

    func save(_ state: MemoryBookState) {
        lock.lock()
        defer { lock.unlock() }
        saveLocked(state)
        gcUnusedImagesLocked(state: state)
    }

    private func saveLocked(_ state: MemoryBookState) {
        if let json = encodeState(state) {
            try? json.data(using: .utf8)?.write(to: storageFile, options: .atomic)
        }
    }

    /// Atomic screen capture bundle matching Android `saveScreenCaptureBundle`:
    /// 1 image file shared between diary (`FOLDER_CAPTURES`) and chat stream, plus back-linked briefings & memory sheets.
    func saveScreenCaptureBundle(
        currentState: MemoryBookState,
        image: UIImage?,
        sourceApp: String?,
        title: String,
        summaryText: String,
        extractedBriefings: [String],
        extractedMemories: [(MemoryCategory, String)],
        userQuestion: String,
        assistantReply: String
    ) -> (state: MemoryBookState, diary: MemoryDiaryEntry) {
        let savedImg = image.flatMap { saveImage($0) }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let cleanApp = sourceApp?.trimmingCharacters(in: .whitespacesAndNewlines)
        let appOrNil = (cleanApp?.isEmpty == false) ? cleanApp : nil
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)

        let diary = MemoryDiaryEntry(
            folderId: Self.folderCaptures,
            title: String((cleanTitle.isEmpty ? "随屏摘录" : cleanTitle).prefix(36)),
            content: summaryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? assistantReply.trimmingCharacters(in: .whitespacesAndNewlines)
                : summaryText.trimmingCharacters(in: .whitespacesAndNewlines),
            createdAtMs: now,
            updatedAtMs: now,
            pinned: false,
            starred: false,
            aiReadable: true,
            imageId: savedImg?.imageId,
            imageSizeKb: savedImg?.sizeKb ?? 0,
            sourceApp: appOrNil
        )

        let linkedBriefings = extractedBriefings.map { b in
            MemoryBriefingItem(text: b, sourceDiaryId: diary.id, sourceApp: appOrNil)
        }
        var badge = "已存至随屏摘录"
        if !linkedBriefings.isEmpty { badge += " · 已写入简报" }
        badge += " · 查看"

        let uMsg = MemoryChatMessage(
            role: "user",
            text: userQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "帮我记录并总结一下当前画面" : userQuestion.trimmingCharacters(in: .whitespacesAndNewlines),
            createdAtMs: now - 5,
            imageId: savedImg?.imageId,
            sourceTag: appOrNil ?? "随屏摘录"
        )
        let aMsg = MemoryChatMessage(
            role: "assistant",
            text: assistantReply.trimmingCharacters(in: .whitespacesAndNewlines),
            createdAtMs: now,
            sourceTag: appOrNil ?? "随屏摘录",
            badgeText: badge,
            badgeTargetView: "DIARY_DETAIL",
            badgeDiaryId: diary.id
        )

        var next = currentState
        next.messages = Array((next.messages + [uMsg, aMsg]).suffix(Self.maxMessages))
        next.diaries = Array(([diary] + next.diaries).prefix(Self.maxDiaries))
        next.briefings = Array((next.briefings + linkedBriefings).suffix(Self.maxBriefings))
        for (cat, fact) in extractedMemories {
            next = next.withSheet(cat, content: Self.appendToMemorySheet(next.sheet(for: cat), entry: fact), nowMs: now)
        }
        save(next)
        return (next, diary)
    }

    // MARK: - Android-Compatible JSON & ZIP Backup / Restore

    func exportJsonBackupData(_ state: MemoryBookState) -> Data? {
        encodeState(state)?.data(using: .utf8)
    }

    func exportFullZipBackupData(_ state: MemoryBookState) -> (data: Data, imageCount: Int)? {
        guard let jsonData = exportJsonBackupData(state) else { return nil }
        var entries: [ZipArchiveMini.Entry] = [
            ZipArchiveMini.Entry(name: Self.fileName, data: jsonData)
        ]
        var referenced = Set<String>()
        for m in state.messages { if let id = m.imageId, !id.isEmpty { referenced.insert(id) } }
        for d in state.diaries { if let id = d.imageId, !id.isEmpty { referenced.insert(id) } }

        var imgCount = 0
        for id in referenced {
            let url = imageURL(for: id)
            if let imgData = try? Data(contentsOf: url) {
                entries.append(ZipArchiveMini.Entry(name: "\(Self.imagesDirName)/\(id).webp", data: imgData))
                imgCount += 1
            }
        }
        return (ZipArchiveMini.createZip(entries: entries), imgCount)
    }

    func importBackupData(_ bytes: Data) throws -> MemoryBookState {
        let isZip = bytes.count >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B
        let decoded: MemoryBookState
        if isZip {
            let entries = ZipArchiveMini.readZip(data: bytes)
            var jsonText: String?
            for entry in entries {
                let normalized = entry.name.replacingOccurrences(of: "\\", with: "/").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                if normalized == Self.fileName || normalized.hasSuffix(".json") {
                    jsonText = String(data: entry.data, encoding: .utf8)
                } else if normalized.hasPrefix("\(Self.imagesDirName)/"), normalized.hasSuffix(".webp") {
                    let fileName = String(normalized.split(separator: "/").last ?? "")
                    let safe = fileName.range(of: #"^[a-zA-Z0-9_\-]+\.webp$"#, options: .regularExpression) != nil
                    if safe {
                        let outUrl = imagesDir.appendingPathComponent(fileName)
                        try? entry.data.write(to: outUrl, options: .atomic)
                    }
                }
            }
            guard let raw = jsonText else {
                throw NSError(domain: "MemoryBook", code: 1, userInfo: [NSLocalizedDescriptionKey: "备份包内未找到记忆本 JSON 数据"])
            }
            decoded = try decodeState(stripBOM(raw))
        } else {
            guard let raw = String(data: bytes, encoding: .utf8) else {
                throw NSError(domain: "MemoryBook", code: 2, userInfo: [NSLocalizedDescriptionKey: "备份文件编码无效"])
            }
            decoded = try decodeState(stripBOM(raw))
        }
        save(decoded)
        return decoded
    }

    private func stripBOM(_ s: String) -> String {
        var out = s
        if out.hasPrefix("\u{FEFF}") { out.removeFirst() }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - System Prompt & Silent Memory Tag Extraction (1:1 Android)

    static func buildSystemPrompt(
        config: YuzaiPetConfig,
        state: MemoryBookState,
        extraHint: String = ""
    ) -> String {
        let basePersona = PetPersonaFileStore.shared.loadActivePersona(config: config)
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "yyyy年MM月dd日 EEEE HH:mm"
        let nowText = df.string(from: Date())
        let nickname = config.userNickname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "主人" : config.userNickname

        var sb = ""
        sb += basePersona + "\n"
        sb += "【当前场景：鱼仔 · 记忆本持续对话空间】\n"
        sb += "当前时间：\(nowText)；用户称呼：\(nickname)。\n"
        if !config.userProfileSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sb += "主人画像：\(config.userProfileSummary.trimmingCharacters(in: .whitespacesAndNewlines))\n"
        }
        sb += "请用自然、安静、温暖、简洁不啰嗦的中文回复，不要使用多余的彩色 Emoji 堆砌。\n"

        if config.aiMemoryEnabled {
            if !state.prefSheet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                sb += "\n【用户长期记忆 · 个人偏好】\n\(state.prefSheet.trimmingCharacters(in: .whitespacesAndNewlines))\n"
            }
            if !state.habitSheet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                sb += "\n【用户长期记忆 · 习惯与常用】\n\(state.habitSheet.trimmingCharacters(in: .whitespacesAndNewlines))\n"
            }
            if !state.promiseSheet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                sb += "\n【用户长期记忆 · 彼此约定】\n\(state.promiseSheet.trimmingCharacters(in: .whitespacesAndNewlines))\n"
            }
            let activeBriefings = state.briefings.filter { !$0.done }.suffix(12)
            if !activeBriefings.isEmpty {
                sb += "\n【用户近期行动简报 / 待办】\n"
                for b in activeBriefings {
                    sb += "- (\(b.dateKey)) \(b.text)\n"
                }
            }
            let readableDiaries = state.diaries.filter { $0.aiReadable }.prefix(10)
            if !readableDiaries.isEmpty {
                sb += "\n【用户主动授权 AI 可读的日记与随屏摘录（未授权的私密日记你无权看到）】\n"
                for d in readableDiaries {
                    sb += "- 《\(d.title)》(\(dateKey(of: d.createdAtMs)))：\(String(d.content.prefix(260)))\n"
                }
            }
        }

        if !extraHint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sb += "\n\(extraHint)\n"
        }

        sb += """

【静默记忆写入协议（严禁向用户解释这些标签）】
- 如果用户明确提到今天/近期的待办、日程、取件码或计划，可在回复末尾附带：[BRIEFING:简短清晰的待办内容]
- 如果用户明确告诉你个人偏好，附带：[REMEMBER_PREF:一句话偏好]
- 如果用户提到常用习惯、作息或常用信息，附带：[REMEMBER_HABIT:一句话习惯]
- 如果用户定下重要约定/规则，附带：[REMEMBER_PROMISE:一句话约定]
- 如果用户明确说“帮我记篇日记/记下来/把这张图做个记录”，附带：[DIARY:精炼标题|结构化要点或完整正文]
- 普通闲聊不要硬加标签。
"""
        return sb
    }

    static func extractStructuredActions(rawReply: String) -> MemoryAiExtraction {
        let briefings = allGroup1Matches(tagBriefing, in: rawReply).filter { $0.count >= 2 }
        var memories: [(MemoryCategory, String)] = []
        for s in allGroup1Matches(tagPref, in: rawReply) where s.count >= 2 { memories.append((.preference, s)) }
        for s in allGroup1Matches(tagHabit, in: rawReply) where s.count >= 2 { memories.append((.habit, s)) }
        for s in allGroup1Matches(tagPromise, in: rawReply) where s.count >= 2 { memories.append((.promise, s)) }
        for s in allGroup1Matches(tagGenericRemember, in: rawReply) where s.count >= 2 { memories.append((.preference, s)) }

        var diary: (String, String)? = nil
        let ns = rawReply as NSString
        if let m = tagDiary.firstMatch(in: rawReply, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges >= 3 {
            let t = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            let c = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !c.isEmpty {
                diary = (t.isEmpty ? "随手记录" : t, c)
            }
        }

        var clean = rawReply
        for rx in [tagBriefing, tagPref, tagHabit, tagPromise, tagGenericRemember, tagDiary] {
            clean = rx.stringByReplacingMatches(in: clean, range: NSRange(location: 0, length: (clean as NSString).length), withTemplate: "")
        }
        clean = clean.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return MemoryAiExtraction(
            cleanReply: clean.isEmpty ? "已为你记录好。" : clean,
            newBriefings: briefings,
            newMemories: memories,
            newDiary: diary
        )
    }

    private static func allGroup1Matches(_ rx: NSRegularExpression, in text: String) -> [String] {
        let ns = text as NSString
        return rx.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard m.numberOfRanges >= 2 else { return nil }
            return ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    // MARK: - Exact JSON v2 Encode / Decode (Android Parity)

    func encodeState(_ state: MemoryBookState) -> String? {
        var root: [String: Any] = [
            "version": 2,
            "exportedAtMs": Int64(Date().timeIntervalSince1970 * 1000),
            "prefSheet": state.prefSheet,
            "habitSheet": state.habitSheet,
            "promiseSheet": state.promiseSheet,
            "memoryUpdatedAtMs": state.memoryUpdatedAtMs,
        ]
        if let dark = state.darkThemeOverride {
            root["darkThemeOverride"] = dark
        }

        root["messages"] = state.messages.suffix(Self.maxMessages).map { m -> [String: Any] in
            var obj: [String: Any] = [
                "id": m.id,
                "role": m.role,
                "text": m.text,
                "createdAtMs": m.createdAtMs,
            ]
            if let v = m.imageId { obj["imageId"] = v }
            if let v = m.sourceTag { obj["sourceTag"] = v }
            if let v = m.badgeText { obj["badgeText"] = v }
            if let v = m.badgeTargetView { obj["badgeTargetView"] = v }
            if let v = m.badgeDiaryId { obj["badgeDiaryId"] = v }
            return obj
        }

        root["folders"] = state.folders.map { f -> [String: Any] in
            ["id": f.id, "name": f.name, "builtIn": f.builtIn]
        }

        root["diaries"] = state.diaries.prefix(Self.maxDiaries).map { d -> [String: Any] in
            var obj: [String: Any] = [
                "id": d.id,
                "folderId": d.folderId,
                "title": d.title,
                "content": d.content,
                "createdAtMs": d.createdAtMs,
                "updatedAtMs": d.updatedAtMs,
                "pinned": d.pinned,
                "starred": d.starred,
                "aiReadable": d.aiReadable,
            ]
            if let v = d.imageId { obj["imageId"] = v }
            if d.imageSizeKb > 0 { obj["imageSizeKb"] = d.imageSizeKb }
            if let v = d.sourceApp { obj["sourceApp"] = v }
            return obj
        }

        root["briefings"] = state.briefings.suffix(Self.maxBriefings).map { b -> [String: Any] in
            var obj: [String: Any] = [
                "id": b.id,
                "text": b.text,
                "dateKey": b.dateKey,
                "done": b.done,
                "createdAtMs": b.createdAtMs,
            ]
            if let v = b.sourceDiaryId { obj["sourceDiaryId"] = v }
            if let v = b.sourceApp { obj["sourceApp"] = v }
            return obj
        }

        root["longTermMemories"] = [] as [[String: Any]]

        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func decodeState(_ raw: String) throws -> MemoryBookState {
        guard let data = raw.data(using: .utf8),
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "MemoryBook", code: 3, userInfo: [NSLocalizedDescriptionKey: "JSON 格式无效"])
        }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        var rawFolders: [MemoryDiaryFolder] = []
        if let arr = root["folders"] as? [[String: Any]] {
            for o in arr {
                let id = (o["id"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                let name = (o["name"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                if !id.isEmpty && !name.isEmpty {
                    rawFolders.append(MemoryDiaryFolder(id: id, name: name, builtIn: o["builtIn"] as? Bool ?? false))
                }
            }
        }
        if rawFolders.isEmpty { rawFolders = Self.defaultFolders }
        if !rawFolders.contains(where: { $0.id == Self.folderCaptures }) {
            rawFolders.insert(MemoryDiaryFolder(id: Self.folderCaptures, name: "随屏摘录", builtIn: true), at: 0)
        }

        var messages: [MemoryChatMessage] = []
        if let arr = root["messages"] as? [[String: Any]] {
            for (idx, o) in arr.enumerated() {
                let role = (o["role"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                let text = (o["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let imageId = nonBlank(o["imageId"] as? String)
                if (role == "user" || role == "assistant") && (!text.isEmpty || imageId != nil) {
                    messages.append(MemoryChatMessage(
                        id: nonBlank(o["id"] as? String) ?? "msg_\(idx)",
                        role: role,
                        text: text,
                        createdAtMs: int64Value(o["createdAtMs"]) ?? nowMs,
                        imageId: imageId,
                        sourceTag: nonBlank(o["sourceTag"] as? String),
                        badgeText: nonBlank(o["badgeText"] as? String),
                        badgeTargetView: nonBlank(o["badgeTargetView"] as? String),
                        badgeDiaryId: nonBlank(o["badgeDiaryId"] as? String)
                    ))
                }
            }
        }

        var diaries: [MemoryDiaryEntry] = []
        if let arr = root["diaries"] as? [[String: Any]] {
            for (idx, o) in arr.enumerated() {
                let title = (o["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let content = (o["content"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let imageId = nonBlank(o["imageId"] as? String)
                if !title.isEmpty || !content.isEmpty || imageId != nil {
                    let created = int64Value(o["createdAtMs"]) ?? nowMs
                    diaries.append(MemoryDiaryEntry(
                        id: nonBlank(o["id"] as? String) ?? "diary_\(idx)",
                        folderId: nonBlank(o["folderId"] as? String) ?? Self.folderIdeas,
                        title: title.isEmpty ? "无标题日记" : title,
                        content: content,
                        createdAtMs: created,
                        updatedAtMs: int64Value(o["updatedAtMs"]) ?? created,
                        pinned: o["pinned"] as? Bool ?? false,
                        starred: o["starred"] as? Bool ?? false,
                        aiReadable: o["aiReadable"] as? Bool ?? false,
                        imageId: imageId,
                        imageSizeKb: (o["imageSizeKb"] as? NSNumber)?.intValue ?? 0,
                        sourceApp: nonBlank(o["sourceApp"] as? String)
                    ))
                }
            }
        }

        var briefings: [MemoryBriefingItem] = []
        if let arr = root["briefings"] as? [[String: Any]] {
            for (idx, o) in arr.enumerated() {
                let text = (o["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    briefings.append(MemoryBriefingItem(
                        id: nonBlank(o["id"] as? String) ?? "brief_\(idx)",
                        text: text,
                        dateKey: nonBlank(o["dateKey"] as? String) ?? Self.todayDateKey(),
                        done: o["done"] as? Bool ?? false,
                        createdAtMs: int64Value(o["createdAtMs"]) ?? nowMs,
                        sourceDiaryId: nonBlank(o["sourceDiaryId"] as? String),
                        sourceApp: nonBlank(o["sourceApp"] as? String)
                    ))
                }
            }
        }

        // v1 legacy migration
        var prefSheet = (root["prefSheet"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var habitSheet = (root["habitSheet"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var promiseSheet = (root["promiseSheet"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if prefSheet.isEmpty && habitSheet.isEmpty && promiseSheet.isEmpty,
           let arr = root["longTermMemories"] as? [[String: Any]], !arr.isEmpty {
            var pLines: [String] = [], hLines: [String] = [], prLines: [String] = []
            for o in arr {
                let text = (o["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let cat = MemoryCategory(rawValue: o["category"] as? String ?? "") ?? .preference
                switch cat {
                case .preference: pLines.append(text)
                case .habit: hLines.append(text)
                case .promise: prLines.append(text)
                }
            }
            prefSheet = Self.renumberSheetLines(pLines)
            habitSheet = Self.renumberSheetLines(hLines)
            promiseSheet = Self.renumberSheetLines(prLines)
        }

        let darkOverride = root["darkThemeOverride"] as? Bool

        return MemoryBookState(
            messages: messages,
            folders: rawFolders,
            diaries: diaries,
            briefings: briefings,
            longTermMemories: [],
            prefSheet: prefSheet,
            habitSheet: habitSheet,
            promiseSheet: promiseSheet,
            memoryUpdatedAtMs: int64Value(root["memoryUpdatedAtMs"]) ?? 0,
            darkThemeOverride: darkOverride
        )
    }

    private func nonBlank(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    private func int64Value(_ v: Any?) -> Int64? {
        if let n = v as? NSNumber { return n.int64Value }
        return nil
    }
}

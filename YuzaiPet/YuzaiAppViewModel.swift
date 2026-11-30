import Combine
import Foundation
import SwiftUI
import UIKit

enum MainWorkspaceSection: Equatable {
    case petStage
    case chat
    case diary
    case memory
    case calendar
}

enum MemorySubTab: String, CaseIterable, Identifiable {
    case briefing = "BRIEFING"
    case preference = "PREFERENCE"
    case habit = "HABIT"
    case promise = "PROMISE"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .briefing: return "行动简报"
        case .preference: return "偏好"
        case .habit: return "习惯与常用"
        case .promise: return "约定"
        }
    }
}

@MainActor
final class YuzaiAppViewModel: ObservableObject {
    @Published var config: YuzaiPetConfig {
        didSet {
            YuzaiConfigStorage.save(config)
            pipController.petName = config.petName
            pipController.setAutoPiP(config.autoPiPOnBackground)
        }
    }
    @Published var book: MemoryBookState {
        didSet {
            MemoryBookStore.shared.save(book)
            syncPiPState()
        }
    }

    // Navigation & UI state
    @Published var section: MainWorkspaceSection = .chat
    @Published var memorySubTab: MemorySubTab = .briefing
    @Published var selectedFolderFilter: String = "ALL" // "ALL" | "AI_READABLE" | folderId
    @Published var briefingScope: BriefingScope = .today
    @Published var drawerOpen: Bool = false
    @Published var showAiSettings: Bool = false
    @Published var showSearchBar: Bool = false
    @Published var searchQuery: String = ""
    @Published var activeDiaryDetailId: String? = nil
    @Published var selectedDiaryIds: Set<String> = []
    @Published var toastMessage: String? = nil
    @Published var focusComposerTrigger: Int = 0

    // Pet & Chat runtime state
    @Published var currentState: PetAnimState = .idle {
        didSet { pipController.currentState = currentState }
    }
    @Published var bubbleText: String = "鱼嘟嘟已就绪：支持画中画活体悬浮、主屏小组件直达对话、以及随屏摘录总结！" {
        didSet { pipController.subtitleText = bubbleText }
    }
    @Published var isThinking: Bool = false
    @Published var pendingImageId: String? = nil
    @Published var pendingImageSizeKb: Int = 0
    @Published var clipboardHintImage: UIImage? = nil
    @Published var clipboardHintText: String? = nil

    // Persona file live text
    @Published var personaEditorText: String = ""
    @Published var storageStats: MemoryStorageStats = MemoryStorageStats()

    let voiceEngine = SpeechAndVoiceEngine()
    let pipController = PiPPetController()

    private var toastTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    init() {
        let loadedConfig = YuzaiConfigStorage.load()
        let loadedBook = MemoryBookStore.shared.load()
        self.config = loadedConfig
        self.book = loadedBook
        self.personaEditorText = PetPersonaFileStore.shared.loadActivePersona(config: loadedConfig)
        self.storageStats = MemoryBookStore.shared.computeStorageStats()

        pipController.petName = loadedConfig.petName
        pipController.subtitleText = bubbleText
        pipController.setAutoPiP(loadedConfig.autoPiPOnBackground)

        voiceEngine.onSpeakingChanged = { [weak self] speaking in
            guard let self else { return }
            if speaking {
                self.currentState = .talk
            } else if self.currentState == .talk {
                self.currentState = self.config.roamingEnabled ? .walk : .idle
            }
        }

        pipController.onRestoreForChat = { [weak self] in
            guard let self else { return }
            self.section = .chat
            self.drawerOpen = false
            self.showAiSettings = false
            self.focusComposerTrigger += 1
            self.showToast("已从画中画回到对话，直接输入或点麦克风开聊")
        }

        pipController.onStatusMessage = { [weak self] msg in
            self?.showToast(msg)
        }

        pipController.onPiPPlayPauseTapped = { [weak self] in
            guard let self else { return }
            let order: [PetAnimState] = [.idle, .happy, .music, .walk, .sleep]
            let idx = order.firstIndex(of: self.currentState) ?? 0
            self.currentState = order[(idx + 1) % order.count]
            if let tip = self.book.latestMemoryHighlight {
                self.bubbleText = tip
                self.voiceEngine.speak(tip, config: self.config, emotion: .happy)
            }
        }

        NotificationCenter.default.publisher(for: .yuzaiMemoryBookDidUpdateExternally)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.reloadFromDisk()
            }
            .store(in: &cancellables)
    }

    func reloadFromDisk() {
        book = MemoryBookStore.shared.load()
        storageStats = MemoryBookStore.shared.computeStorageStats()
    }

    func syncPiPState() {
        pipController.currentState = currentState
        pipController.subtitleText = bubbleText
        if let dark = book.darkThemeOverride {
            pipController.isDark = dark
        }
    }

    func showToast(_ message: String) {
        toastMessage = message
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if !Task.isCancelled {
                toastMessage = nil
            }
        }
    }

    // MARK: - Deep Link Handling (Widget & Shortcuts)

    func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "yuzaipet" else { return }
        let host = (url.host ?? "").lowercased()
        drawerOpen = false
        showAiSettings = false
        switch host {
        case "chat":
            section = .chat
            focusComposerTrigger += 1
        case "voice":
            section = .chat
            startOrStopVoiceInput()
        case "capture":
            section = .diary
            selectedFolderFilter = MemoryBookStore.folderCaptures
            checkClipboardForCapture()
        case "pip":
            section = .petStage
            pipController.startPiP()
        case "pet":
            section = .petStage
        default:
            section = .chat
        }
    }

    // MARK: - Scheme C: Clipboard Image / Text Detection for Xiaohongshu & Quick Capture

    func checkClipboardForCapture() {
        let pb = UIPasteboard.general
        if pb.hasImages, let img = pb.image {
            clipboardHintImage = img
            clipboardHintText = nil
        } else if pb.hasStrings, let str = pb.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                  str.count >= 6,
                  (str.contains("xiaohongshu") || str.contains("xhslink") || str.contains("http") || str.count >= 24) {
            clipboardHintText = str
            clipboardHintImage = nil
        }
    }

    func dismissClipboardHint() {
        clipboardHintImage = nil
        clipboardHintText = nil
    }

    func summarizeCapturedImage(_ image: UIImage, question: String = "帮我总结这张画面的核心重点，如果有值得记住的攻略/信息或待办请一并提取。", sourceApp: String = "随屏摘录") {
        dismissClipboardHint()
        section = .chat
        guard !isThinking else { return }
        isThinking = true
        bubbleText = "鱼嘟嘟正在看图总结..."
        currentState = .idle

        Task {
            let scaled = MemoryBookStore.shared.resizeImage(image, maxLongSide: 1024)
            let b64 = scaled.jpegData(compressionQuality: 0.78)?.base64EncodedString()
            let rawReply: String
            if config.hasLiveAiCredentials {
                let prompt = MemoryBookStore.buildSystemPrompt(
                    config: config,
                    state: book,
                    extraHint: "【随屏摘录模式】请提炼这张图片（来源：\(sourceApp)）的关键要点；若含待办或个人喜好请按静默记忆协议输出标签。"
                )
                do {
                    rawReply = try await AiCuratorService.askAboutScreen(
                        config: config,
                        systemPrompt: prompt,
                        question: question,
                        screenshotJpegBase64: b64
                    )
                } catch {
                    rawReply = "图片已安全存入「随屏摘录」，AI 总结失败：\(error.localizedDescription)"
                }
            } else {
                try? await Task.sleep(nanoseconds: 350_000_000)
                rawReply = "已将画面安全存入「随屏摘录」（演示模式）。在「AI 设置」启用 AI 并填入支持看图的模型 Key（如豆包视觉 / 通义千问 VL / Gemini）即可自动提炼图文干货！"
            }

            let extracted = MemoryBookStore.extractStructuredActions(rawReply: rawReply)
            let title = extracted.newDiary?.0 ?? "\(sourceApp) · 图文摘录"
            let summary = extracted.newDiary?.1 ?? extracted.cleanReply
            let res = MemoryBookStore.shared.saveScreenCaptureBundle(
                currentState: book,
                image: image,
                sourceApp: sourceApp,
                title: title,
                summaryText: summary,
                extractedBriefings: extracted.newBriefings,
                extractedMemories: extracted.newMemories,
                userQuestion: question,
                assistantReply: extracted.cleanReply
            )
            book = res.state
            storageStats = MemoryBookStore.shared.computeStorageStats()
            isThinking = false
            bubbleText = extracted.cleanReply
            currentState = .happy
            voiceEngine.speak(extracted.cleanReply, config: config, emotion: .happy)
            showToast("已存入「随屏摘录」")
        }
    }

    // MARK: - Pet Stage Interactions

    func triggerTapGreeting() {
        if config.tapPetStartsVoice {
            startOrStopVoiceInput()
            return
        }
        let highlight = book.latestMemoryHighlight
        let lines = [
            "噗噜噜～今天也要保持好心情呀！",
            "我在呢！开启画中画就能在主屏幕和小红书上面一直陪着你～",
            "摸摸鱼头，万事不愁 ✨",
            highlight ?? "快去记忆本给我写点偏好或待办吧～",
        ]
        let pick = lines.randomElement() ?? lines[0]
        bubbleText = pick
        currentState = .happy
        voiceEngine.speak(pick, config: config, emotion: .happy)
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if !voiceEngine.isSpeaking && currentState == .happy {
                currentState = config.roamingEnabled ? .walk : .idle
            }
        }
    }

    // MARK: - Voice Input

    func startOrStopVoiceInput() {
        voiceEngine.startListening(config: config) { [weak self] recognized in
            guard let self else { return }
            let clean = recognized.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return }
            self.sendChatMessage(clean, sourceTag: "语音对话")
        }
    }

    // MARK: - Chat + 0ms Local Skill + MemoryBook Silent Tag Extraction

    func attachPhoto(_ image: UIImage) {
        if let saved = MemoryBookStore.shared.saveImage(image) {
            pendingImageId = saved.imageId
            pendingImageSizeKb = saved.sizeKb
            storageStats = MemoryBookStore.shared.computeStorageStats()
            showToast("已附加图片（\(saved.sizeKb) KB 单文件引用）")
        }
    }

    func removePendingImage() {
        pendingImageId = nil
        pendingImageSizeKb = 0
        MemoryBookStore.shared.save(book) // triggers GC for unreferenced image
        storageStats = MemoryBookStore.shared.computeStorageStats()
    }

    func sendChatMessage(_ rawText: String, sourceTag: String? = nil) {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let imgId = pendingImageId
        guard (!trimmed.isEmpty || imgId != nil), !isThinking else { return }

        pendingImageId = nil
        pendingImageSizeKb = 0
        let userText = trimmed.isEmpty ? "请帮我看看这张图并记下重点" : trimmed
        let now = Int64(Date().timeIntervalSince1970 * 1000)

        let userMsg = MemoryChatMessage(
            role: "user",
            text: userText,
            createdAtMs: now,
            imageId: imgId,
            sourceTag: sourceTag
        )
        book.messages = Array((book.messages + [userMsg]).suffix(MemoryBookStore.maxMessages))

        // 1. 0ms Local Skill Engine (only when no image attached)
        if imgId == nil, let skill = AssistantSkillEngine.tryExecuteLocally(userText) {
            var badgeText: String? = nil
            var badgeTarget: String? = nil
            if let mem = skill.newMemoryPref {
                book = book.withSheet(.preference, content: MemoryBookStore.appendToMemorySheet(book.prefSheet, entry: mem))
                badgeText = "已写入偏好记忆 · 查看"
                badgeTarget = "MEMORY"
            }
            if let b = skill.newBriefing {
                book.briefings.append(MemoryBriefingItem(text: b))
                badgeText = "已加入行动简报 · 查看"
                badgeTarget = "MEMORY"
            }
            let aMsg = MemoryChatMessage(
                role: "assistant",
                text: skill.reply,
                createdAtMs: now + 5,
                sourceTag: "本机 0ms 技能",
                badgeText: badgeText,
                badgeTargetView: badgeTarget
            )
            book.messages = Array((book.messages + [aMsg]).suffix(MemoryBookStore.maxMessages))
            bubbleText = skill.reply
            currentState = skill.mood
            voiceEngine.speak(skill.reply, config: config, emotion: .happy)
            if let pipFlag = skill.triggerPiP {
                if pipFlag { pipController.startPiP() } else { pipController.stopPiP() }
            }
            if let url = skill.openExternalURL {
                UIApplication.shared.open(url)
            }
            return
        }

        // 2. AI Curator (Live BYOK or Demo Mode)
        isThinking = true
        bubbleText = "\(config.petName)正在思考..."
        Task {
            let rawReply: String
            if config.hasLiveAiCredentials {
                let sysPrompt = MemoryBookStore.buildSystemPrompt(config: config, state: book)
                let history = book.messages.dropLast().filter { $0.id != "welcome_0" && !$0.text.isEmpty }.suffix(16).map {
                    AiChatTurn(role: $0.role, content: $0.text)
                }
                let b64 = imgId.flatMap { MemoryBookStore.shared.encodeImageAsJpegBase64ForAi(imageId: $0) }
                do {
                    rawReply = try await AiCuratorService.chatWithMemoryBook(
                        config: config,
                        systemPrompt: sysPrompt,
                        history: history,
                        userMessage: userText,
                        imageJpegBase64: b64
                    )
                } catch {
                    rawReply = "连接大模型失败：\(error.localizedDescription)"
                }
            } else {
                rawReply = await generateOfflineDemoReply(userText: userText, hasImage: imgId != nil)
            }

            let extracted = MemoryBookStore.extractStructuredActions(rawReply: rawReply)
            let replyTime = Int64(Date().timeIntervalSince1970 * 1000)

            var badgeText: String? = nil
            var badgeTarget: String? = nil
            var badgeDiaryId: String? = nil

            var next = book
            if !extracted.newBriefings.isEmpty {
                for b in extracted.newBriefings {
                    next.briefings.append(MemoryBriefingItem(text: b))
                }
                badgeText = "已写入行动简报 · 查看"
                badgeTarget = "MEMORY"
            }
            if !extracted.newMemories.isEmpty {
                for (cat, fact) in extracted.newMemories {
                    next = next.withSheet(cat, content: MemoryBookStore.appendToMemorySheet(next.sheet(for: cat), entry: fact), nowMs: replyTime)
                }
                badgeText = "已记住 \(extracted.newMemories.count) 条长期记忆 · 查看"
                badgeTarget = "MEMORY"
            }
            if let (dTitle, dContent) = extracted.newDiary {
                let entry = MemoryDiaryEntry(
                    folderId: imgId != nil ? MemoryBookStore.folderCaptures : MemoryBookStore.folderIdeas,
                    title: dTitle,
                    content: dContent,
                    createdAtMs: replyTime,
                    updatedAtMs: replyTime,
                    aiReadable: imgId != nil,
                    imageId: imgId
                )
                next.diaries.insert(entry, at: 0)
                badgeText = imgId != nil ? "已存至随屏摘录 · 查看" : "已记入日记 · 查看"
                badgeTarget = "DIARY_DETAIL"
                badgeDiaryId = entry.id
            }

            let aMsg = MemoryChatMessage(
                role: "assistant",
                text: extracted.cleanReply,
                createdAtMs: replyTime,
                sourceTag: sourceTag,
                badgeText: badgeText,
                badgeTargetView: badgeTarget,
                badgeDiaryId: badgeDiaryId
            )
            next.messages = Array((next.messages + [aMsg]).suffix(MemoryBookStore.maxMessages))
            book = next
            storageStats = MemoryBookStore.shared.computeStorageStats()
            isThinking = false
            bubbleText = extracted.cleanReply

            let emotion = AiCuratorService.inferEmotion(from: extracted.cleanReply)
            currentState = emotion.mappedAnimState
            voiceEngine.speak(extracted.cleanReply, config: config, emotion: emotion)
        }
    }

    private func generateOfflineDemoReply(userText: String, hasImage: Bool) async -> String {
        try? await Task.sleep(nanoseconds: 320_000_000)
        if hasImage {
            return "已把图片按单文件引用存好了！[DIARY:图片随手记|用户发送了一张图片：\(userText)]（演示模式 · 在「AI 设置」开启 AI 并填入多模态 Key 后即可真实识图总结）"
        }
        if userText.contains("日记") || userText.contains("记下来") {
            return "好的，已经帮你记成一篇私密日记啦。[DIARY:今日随笔|\(userText)]"
        }
        if userText.contains("待办") || userText.contains("简报") || userText.contains("明天") {
            return "明白，已同步记进你的行动简报。[BRIEFING:\(userText.prefix(40))]"
        }
        if userText.contains("喜欢") || userText.contains("偏好") {
            return "记在个人偏好纸页里啦，下次聊天我会自动想起。[REMEMBER_PREF:\(userText.prefix(40))]"
        }
        if userText.contains("累") || userText.contains("困") {
            return "辛苦啦，先歇一会儿吧，我陪你一起打个小盹。"
        }
        if userText.contains("歌") || userText.contains("音乐") {
            currentState = .music
            return "放首轻松的歌吧，我来给你打节拍。"
        }
        let hint = book.latestMemoryHighlight.map { "（\($0)）" } ?? ""
        return "收到「\(userText.prefix(24))」啦\(hint)。点左上角菜单进入「AI 设置」填入你的 API Key 即可解锁完整多模态大模型与自动记忆提炼。"
    }

    // MARK: - Diary & Memory Operations

    func addDiaryQuick(title: String, content: String, folderId: String? = nil) {
        let cleanContent = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanContent.isEmpty else { return }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedFolder: String
        if let f = folderId, f != "ALL", f != "AI_READABLE" {
            resolvedFolder = f
        } else {
            resolvedFolder = MemoryBookStore.folderIdeas
        }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let entry = MemoryDiaryEntry(
            folderId: resolvedFolder,
            title: cleanTitle.isEmpty ? String(cleanContent.prefix(18)) : cleanTitle,
            content: cleanContent,
            createdAtMs: now,
            updatedAtMs: now,
            aiReadable: resolvedFolder == MemoryBookStore.folderCaptures
        )
        book.diaries.insert(entry, at: 0)
        showToast("已保存日记")
    }

    func addFolder(name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let id = "folder_\(UUID().uuidString.prefix(6).lowercased())"
        book.folders.append(MemoryDiaryFolder(id: id, name: String(clean.prefix(14)), builtIn: false))
        showToast("已新建文件夹「\(clean)」")
    }

    func toggleSelectDiary(_ id: String) {
        if selectedDiaryIds.contains(id) {
            selectedDiaryIds.remove(id)
        } else {
            selectedDiaryIds.insert(id)
        }
    }

    func batchMoveSelectedDiaries(to folderId: String) {
        for i in book.diaries.indices where selectedDiaryIds.contains(book.diaries[i].id) {
            book.diaries[i].folderId = folderId
        }
        selectedDiaryIds.removeAll()
        showToast("已批量移动")
    }

    func batchTogglePinSelectedDiaries() {
        let anyUnpinned = book.diaries.contains { selectedDiaryIds.contains($0.id) && !$0.pinned }
        for i in book.diaries.indices where selectedDiaryIds.contains(book.diaries[i].id) {
            book.diaries[i].pinned = anyUnpinned
        }
        selectedDiaryIds.removeAll()
        showToast(anyUnpinned ? "已置顶所选日记" : "已取消置顶")
    }

    func batchToggleAiReadableSelectedDiaries() {
        let anyPrivate = book.diaries.contains { selectedDiaryIds.contains($0.id) && !$0.aiReadable }
        for i in book.diaries.indices where selectedDiaryIds.contains(book.diaries[i].id) {
            book.diaries[i].aiReadable = anyPrivate
        }
        selectedDiaryIds.removeAll()
        showToast(anyPrivate ? "已授权 AI 可读" : "已设为仅自己可见")
    }

    func batchSummarizeSelectedDiaries() {
        let chosen = book.diaries.filter { selectedDiaryIds.contains($0.id) }
        guard !chosen.isEmpty else { return }
        selectedDiaryIds.removeAll()
        let digest = chosen.prefix(6).map { "《\($0.title)》：\($0.content.prefix(180))" }.joined(separator: "\n")
        section = .chat
        sendChatMessage("请帮我把下面这 \(chosen.count) 篇记录做一次结构化总结，并提炼下一步行动建议：\n\(digest)")
    }

    func batchDeleteSelectedDiaries() {
        book.diaries.removeAll { selectedDiaryIds.contains($0.id) }
        selectedDiaryIds.removeAll()
        storageStats = MemoryBookStore.shared.computeStorageStats()
        showToast("已删除并自动回收闲置图片")
    }

    func refineSheetWithAi(_ category: MemoryCategory) async {
        let raw = book.sheet(for: category).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            showToast("当前纸页为空")
            return
        }
        guard config.hasLiveAiCredentials else {
            let renumbered = MemoryBookStore.renumberSheetLines(MemoryBookStore.extractSheetLines(raw))
            book = book.withSheet(category, content: renumbered)
            showToast("已按本机去重重排（接入 API Key 可 AI 智能精炼）")
            return
        }
        showToast("正在 AI 精炼「\(category.sheetTitle)」...")
        do {
            let refined = try await AiCuratorService.refineMemorySheet(config: config, categoryTitle: category.sheetTitle, rawSheet: raw)
            let formatted = MemoryBookStore.renumberSheetLines(MemoryBookStore.extractSheetLines(refined))
            book = book.withSheet(category, content: formatted)
            showToast("AI 精炼完成")
        } catch {
            showToast("精炼失败：\(error.localizedDescription)")
        }
    }

    func clearChatMessages() {
        book.messages = [
            MemoryChatMessage(
                id: "welcome_0",
                role: "assistant",
                text: "对话流已清空，但你的长期记忆纸页、行动简报与日记都完好保留着。"
            )
        ]
        storageStats = MemoryBookStore.shared.computeStorageStats()
        showToast("已清空对话记录")
    }

    func savePersonaFromEditor() {
        let info = PetPersonaFileStore.shared.saveInlinePersonaText(personaEditorText, displayName: config.personaFileName)
        config.personaFileName = info.displayName
        showToast("人设已存入私有文档（\(info.charCount) 字 · 约 \(info.estimatedTokens) Token）")
    }
}

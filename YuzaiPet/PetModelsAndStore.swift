import AVFoundation
import SwiftUI

enum PetAnimState: String, CaseIterable, Identifiable {
    case idle, walk, happy, talk, sleep, music
    var id: String { rawValue }

    var label: String {
        switch self {
        case .idle: return "待机"
        case .walk: return "走路"
        case .happy: return "开心"
        case .talk: return "说话"
        case .sleep: return "睡觉"
        case .music: return "听歌"
        }
    }

    var emoji: String {
        switch self {
        case .idle: return "😌"
        case .walk: return "🐾"
        case .happy: return "✨"
        case .talk: return "💬"
        case .sleep: return "💤"
        case .music: return "🎵"
        }
    }
}

struct PetTheme: Identifiable, Equatable {
    let id: String
    let name: String
    let bgTop: Color
    let bgBottom: Color
    let accent: Color
    let isDark: Bool

    static let all: [PetTheme] = [
        PetTheme(
            id: "sea_salt", name: "海盐晴空",
            bgTop: Color(red: 0.93, green: 0.97, blue: 0.99),
            bgBottom: Color(red: 0.80, green: 0.89, blue: 0.95),
            accent: Color(red: 0.23, green: 0.51, blue: 0.96),
            isDark: false
        ),
        PetTheme(
            id: "warm_latte", name: "暖杏奶咖",
            bgTop: Color(red: 0.99, green: 0.96, blue: 0.92),
            bgBottom: Color(red: 0.94, green: 0.87, blue: 0.79),
            accent: Color(red: 0.82, green: 0.52, blue: 0.25),
            isDark: false
        ),
        PetTheme(
            id: "mint_breeze", name: "薄荷微风",
            bgTop: Color(red: 0.92, green: 0.98, blue: 0.96),
            bgBottom: Color(red: 0.78, green: 0.93, blue: 0.88),
            accent: Color(red: 0.05, green: 0.58, blue: 0.53),
            isDark: false
        ),
        PetTheme(
            id: "deep_ocean", name: "深海静谧",
            bgTop: Color(red: 0.09, green: 0.13, blue: 0.21),
            bgBottom: Color(red: 0.05, green: 0.08, blue: 0.14),
            accent: Color(red: 0.34, green: 0.71, blue: 1.00),
            isDark: true
        ),
    ]
}

struct MemoryEntry: Identifiable, Codable, Equatable {
    let id: UUID
    var content: String
    let createdAt: Date

    init(id: UUID = UUID(), content: String, createdAt: Date = Date()) {
        self.id = id
        self.content = content
        self.createdAt = createdAt
    }
}

struct ChatMessage: Identifiable, Equatable {
    let id = UUID()
    let isUser: Bool
    let text: String
    let time = Date()
}

struct AiApiConfig: Codable {
    var baseUrl: String = "https://api.deepseek.com/v1"
    var model: String = "deepseek-chat"
    var apiKey: String = ""
    var demoMode: Bool = true
    var voiceEnabled: Bool = true
    var roamingEnabled: Bool = true
    var themeId: String = "sea_salt"
    var petName: String = "鱼嘟嘟"

    var shouldUseLiveApi: Bool {
        !demoMode && !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct AiPreset: Identifiable {
    let id: String
    let name: String
    let baseUrl: String
    let model: String

    static let all: [AiPreset] = [
        AiPreset(id: "deepseek", name: "DeepSeek", baseUrl: "https://api.deepseek.com/v1", model: "deepseek-chat"),
        AiPreset(id: "doubao", name: "豆包方舟", baseUrl: "https://ark.cn-beijing.volces.com/api/v3", model: "doubao-1-5-lite-32k-250115"),
        AiPreset(id: "qwen", name: "通义千问", baseUrl: "https://dashscope.aliyuncs.com/compatible-mode/v1", model: "qwen-turbo"),
        AiPreset(id: "openai", name: "OpenAI", baseUrl: "https://api.openai.com/v1", model: "gpt-4o-mini"),
    ]
}

@MainActor
final class PetStore: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var config: AiApiConfig {
        didSet { saveConfig() }
    }
    @Published var memories: [MemoryEntry] {
        didSet { saveMemories() }
    }
    @Published var messages: [ChatMessage] = [
        ChatMessage(isUser: false, text: "嗨！我是 iOS 版鱼嘟嘟 🐟 戳我可以互动，也可以在「记忆与对话」里教我记住你的习惯哦～")
    ]
    @Published var currentState: PetAnimState = .idle
    @Published var bubbleText: String = "鱼嘟嘟已就绪，点我或者开启自由漫游试试！"
    @Published var isThinking: Bool = false
    @Published var isSpeaking: Bool = false

    private let synthesizer = AVSpeechSynthesizer()
    private let configKey = "yuzai_ios_config_v1"
    private let memoryKey = "yuzai_ios_memories_v1"

    override init() {
        if let data = UserDefaults.standard.data(forKey: configKey),
           let decoded = try? JSONDecoder().decode(AiApiConfig.self, from: data) {
            self.config = decoded
        } else {
            self.config = AiApiConfig()
        }

        if let data = UserDefaults.standard.data(forKey: memoryKey),
           let decoded = try? JSONDecoder().decode([MemoryEntry].self, from: data) {
            self.memories = decoded
        } else {
            self.memories = [
                MemoryEntry(content: "主人正在同步打造安卓与 iOS 双端鱼仔桌宠"),
            ]
        }

        super.init()
        synthesizer.delegate = self
    }

    var currentTheme: PetTheme {
        PetTheme.all.first { $0.id == config.themeId } ?? PetTheme.all[0]
    }

    func addMemory(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        memories.insert(MemoryEntry(content: trimmed), at: 0)
    }

    func deleteMemory(at offsets: IndexSet) {
        memories.remove(atOffsets: offsets)
    }

    func triggerTapGreeting() {
        let lines = [
            "噗噜噜～今天也要保持好心情呀！",
            "我在呢！有什么需要我帮你想想或者记下来的吗？",
            "摸摸鱼头，万事不愁 ✨",
            memories.first.map { "我还记得：\($0.content) 哦！" } ?? "快去记忆本给我写点小秘密吧～",
        ]
        let pick = lines.randomElement() ?? lines[0]
        bubbleText = pick
        currentState = .happy
        speak(pick)
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if !isSpeaking && currentState == .happy {
                currentState = config.roamingEnabled ? .walk : .idle
            }
        }
    }

    func sendMessage(_ rawText: String) {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isThinking else { return }

        messages.append(ChatMessage(isUser: true, text: text))
        bubbleText = "鱼嘟嘟正在思考..."
        isThinking = true

        // Auto-capture "记住..." into local Memory Book!
        if text.hasPrefix("记住") || text.contains("帮我记住") {
            let cleanMem = text
                .replacingOccurrences(of: "帮我记住", with: "")
                .replacingOccurrences(of: "记住", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: "：:，, "))
            if !cleanMem.isEmpty {
                addMemory(cleanMem)
            }
        }

        Task {
            let reply = await fetchReply(userInput: text)
            isThinking = false
            messages.append(ChatMessage(isUser: false, text: reply))
            bubbleText = reply
            speak(reply)
        }
    }

    func speak(_ text: String) {
        guard config.voiceEnabled else { return }
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.rate = 0.52
        utterance.pitchMultiplier = 1.12
        isSpeaking = true
        currentState = .talk
        synthesizer.speak(utterance)
    }

    func stopSpeaking() {
        synthesizer.stopSpeaking(at: .immediate)
        isSpeaking = false
        if currentState == .talk {
            currentState = .idle
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.isSpeaking = false
            if self.currentState == .talk {
                self.currentState = self.config.roamingEnabled ? .walk : .idle
            }
        }
    }

    private func fetchReply(userInput: String) async -> String {
        if !config.shouldUseLiveApi {
            try? await Task.sleep(nanoseconds: 350_000_000)
            if userInput.contains("记住") {
                return "好嘞，已经悄悄写进我的本地记忆本啦！(演示模式 · 填 API Key 后解锁完整大模型)"
            }
            if userInput.contains("累") || userInput.contains("困") {
                currentState = .sleep
                return "辛苦啦！先歇一会儿吧，我陪你一起打个小盹 zzZ"
            }
            if userInput.contains("歌") || userInput.contains("音乐") {
                currentState = .music
                return "放首轻松的歌吧～我来给你打节拍 🎵"
            }
            let memHint = memories.first.map { "（我记得：\($0.content)）" } ?? ""
            return "收到「\(userInput.prefix(18))」啦！\(memHint) 在「主题与设置」里关闭演示模式并填入 API Key 就能接通真实 AI 大脑哦 ✨"
        }

        let endpoint = config.baseUrl.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) + "/chat/completions"
        guard let url = URL(string: endpoint) else { return "API 地址格式不正确，请检查设置。" }

        let memBlock = memories.prefix(12).map { "- \($0.content)" }.joined(separator: "\n")
        let sysPrompt = """
        你是住在用户 iPad / iPhone 上的可爱智能桌宠「\(config.petName)」，语气自然轻快、温暖贴心，回复尽量简短（1~3句话）。
        以下是你记住的关于主人的长期记忆：
        \(memBlock.isEmpty ? "（暂无记忆）" : memBlock)
        """

        let payload: [String: Any] = [
            "model": config.model,
            "temperature": 0.6,
            "max_tokens": 200,
            "messages": [
                ["role": "system", "content": sysPrompt],
                ["role": "user", "content": userInput],
            ],
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 18
        req.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return "接口返回错误 (\(http.statusCode))，请检查 API Key 和模型名。"
            }
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let choices = json["choices"] as? [[String: Any]],
               let msg = choices.first?["message"] as? [String: Any],
               let content = msg["content"] as? String {
                return content.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return "模型返回了空内容，请稍后再试。"
        } catch {
            return "网络请求失败：\(error.localizedDescription)"
        }
    }

    private func saveConfig() {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: configKey)
        }
    }

    private func saveMemories() {
        if let data = try? JSONEncoder().encode(memories) {
            UserDefaults.standard.set(data, forKey: memoryKey)
        }
    }
}

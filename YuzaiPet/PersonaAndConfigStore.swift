import Foundation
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

enum PetVoiceMode: String, CaseIterable, Codable, Identifiable {
    case systemTts = "SYSTEM_TTS"
    case cloudTts = "CLOUD_TTS"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .systemTts: return "本机语音"
        case .cloudTts: return "云端音色"
        }
    }
}

enum PetEmotion: String, CaseIterable {
    case neutral = "NEUTRAL"
    case happy = "HAPPY"
    case proud = "PROUD"
    case shy = "SHY"
    case surprised = "SURPRISED"
    case sleepy = "SLEEPY"
    case curious = "CURIOUS"
    case comfort = "COMFORT"

    var mappedAnimState: PetAnimState {
        switch self {
        case .happy, .proud, .shy, .surprised: return .happy
        case .sleepy: return .sleep
        case .curious, .comfort, .neutral: return .idle
        }
    }
}

struct AiPreset: Identifiable {
    let id: String
    let name: String
    let baseUrl: String
    let model: String

    static let all: [AiPreset] = [
        AiPreset(id: "doubao", name: "豆包视觉", baseUrl: "https://ark.cn-beijing.volces.com/api/v3", model: "doubao-1-5-vision-pro-32k-250115"),
        AiPreset(id: "qwen", name: "通义千问 VL", baseUrl: "https://dashscope.aliyuncs.com/compatible-mode/v1", model: "qwen-vl-max"),
        AiPreset(id: "deepseek", name: "DeepSeek", baseUrl: "https://api.deepseek.com/v1", model: "deepseek-chat"),
        AiPreset(id: "openai", name: "OpenAI", baseUrl: "https://api.openai.com/v1", model: "gpt-4o-mini"),
        AiPreset(id: "gemini", name: "Gemini", baseUrl: "https://generativelanguage.googleapis.com/v1beta", model: "gemini-2.5-flash"),
    ]
}

struct YuzaiPetConfig: Codable, Equatable {
    // Pet identity & user profile
    var petName: String = "鱼嘟嘟"
    var userNickname: String = "主人"
    var userProfileSummary: String = ""
    var roamingEnabled: Bool = true
    var autoPiPOnBackground: Bool = true

    // Global AI Curator (BYOK)
    var aiChatEnabled: Bool = false
    var aiMemoryEnabled: Bool = true
    var aiBaseUrl: String = "https://api.deepseek.com/v1"
    var aiModel: String = "deepseek-chat"
    var aiApiKey: String = ""
    var emotionProtocolEnabled: Bool = true

    // Standalone Persona file metadata (body stored strictly in Documents/pet_persona/active_persona.md)
    var personaFileName: String = "默认角色档案.md"

    // Speech Input (Hear) — Cloud ASR + Apple native SFSpeechRecognizer fallback
    var preferCloudAsr: Bool = true
    var asrUseGlobalAi: Bool = false
    var asrEndpoint: String = ""
    var asrModel: String = "whisper-1"
    var asrApiKey: String = ""
    var tapPetStartsVoice: Bool = false
    var continuousVoiceEnabled: Bool = true
    var bargeInEnabled: Bool = false

    // Speech Output (Speak) — Apple AVSpeechSynthesizer / Cloud TTS (/audio/speech)
    var voiceEnabled: Bool = true
    var voiceMode: PetVoiceMode = .systemTts
    var voiceRate: Float = 1.05
    var voicePitch: Float = 1.15
    var keepVoicePlayingOnAutoHide: Bool = true
    var cloudTtsUseGlobalAi: Bool = false
    var cloudTtsEndpoint: String = ""
    var cloudTtsModel: String = "tts-1"
    var cloudTtsVoiceId: String = "alloy"
    var cloudTtsApiKey: String = ""

    var hasLiveAiCredentials: Bool {
        aiChatEnabled
            && !aiBaseUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !aiModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !aiApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var effectiveAsrEndpoint: String {
        let own = asrEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        if !own.isEmpty { return own }
        return asrUseGlobalAi ? aiBaseUrl.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }

    var effectiveAsrApiKey: String {
        let own = asrApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !own.isEmpty { return own }
        return asrUseGlobalAi ? aiApiKey.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }

    var effectiveCloudTtsEndpoint: String {
        let own = cloudTtsEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        if !own.isEmpty { return own }
        return cloudTtsUseGlobalAi ? aiBaseUrl.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }

    var effectiveCloudTtsApiKey: String {
        let own = cloudTtsApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !own.isEmpty { return own }
        return cloudTtsUseGlobalAi ? aiApiKey.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }

    static let defaultPersonaShort =
        "你是居住在用户设备上的可爱智能小鱼助手「鱼嘟嘟」，语气自然轻快、简短贴心（每次回复尽量控制在 1~3 句话内），善于陪伴、解答日常问题和给生活小建议。"

    static let personaPresets: [(name: String, body: String)] = [
        ("元气助手", PetPersonaFileStore.defaultTemplateMarkdown(petName: "鱼嘟嘟")),
        ("极简效率", """
# 鱼嘟嘟 · 极简效率管家
## 风格
- 回复直接、清晰、不废话，先给结论再给 1~3 条可执行步骤。
- 帮用户整理待办、会议纪要和随屏摘录时，严格提炼重点与关键数字。
"""),
        ("幽默搭子", """
# 鱼嘟嘟 · 幽默搭子
## 风格
- 风趣机灵、带一点轻快吐槽和暖心情绪价值，日常对话控制在 1~3 句话。
- 发现用户太累或熬夜时，用俏皮的方式劝对方喝水休息。
"""),
    ]
}

struct ImportedPersonaInfo {
    let displayName: String
    let charCount: Int
    let estimatedTokens: Int
    let wasTruncated: Bool
}

/// 1:1 Android `PetPersonaFileStore` — stores up to 50,000 chars in `Documents/pet_persona/active_persona.md`
/// (NEVER stored inside UserDefaults).
final class PetPersonaFileStore {
    static let shared = PetPersonaFileStore()
    static let maxPersonaChars = 50_000

    private let fm = FileManager.default
    private init() {}

    var activeFileURL: URL {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dir = docs.appendingPathComponent("pet_persona", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir.appendingPathComponent("active_persona.md")
    }

    static func estimateTokens(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var cjk = 0
        var other = 0
        for scalar in text.unicodeScalars {
            if scalar.value > 127 {
                cjk += 1
            } else if !CharacterSet.whitespacesAndNewlines.contains(scalar) {
                other += 1
            }
        }
        return max(1, Int(Double(cjk) * 1.15 + Double(other) * 0.35))
    }

    func loadActivePersona(config: YuzaiPetConfig) -> String {
        if fm.fileExists(atPath: activeFileURL.path),
           let text = try? String(contentsOf: activeFileURL, encoding: .utf8) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return String(trimmed.prefix(Self.maxPersonaChars))
            }
        }
        return Self.defaultTemplateMarkdown(petName: config.petName)
    }

    @discardableResult
    func saveInlinePersonaText(_ rawText: String, displayName: String = "自定义人设.md") -> ImportedPersonaInfo {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let wasTruncated = trimmed.count > Self.maxPersonaChars
        let finalText = trimmed.isEmpty
            ? YuzaiPetConfig.defaultPersonaShort
            : String(trimmed.prefix(Self.maxPersonaChars))
        try? finalText.data(using: .utf8)?.write(to: activeFileURL, options: .atomic)
        return ImportedPersonaInfo(
            displayName: displayName,
            charCount: finalText.count,
            estimatedTokens: Self.estimateTokens(finalText),
            wasTruncated: wasTruncated
        )
    }

    func importPersonaDocument(from url: URL) throws -> ImportedPersonaInfo {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let rawData = try Data(contentsOf: url)
        let capped = rawData.prefix(1024 * 1024)
        guard var decoded = String(data: capped, encoding: .utf8) else {
            throw NSError(domain: "PersonaStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法按 UTF-8 读取所选文档，请选择 .md / .txt / .json 文件"])
        }
        if decoded.hasPrefix("\u{FEFF}") { decoded.removeFirst() }
        decoded = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !decoded.isEmpty else {
            throw NSError(domain: "PersonaStore", code: 2, userInfo: [NSLocalizedDescriptionKey: "文档内容为空"])
        }
        if decoded.prefix(512).contains("\u{0000}") {
            throw NSError(domain: "PersonaStore", code: 3, userInfo: [NSLocalizedDescriptionKey: "所选文件不是纯文本文档"])
        }
        let name = url.lastPathComponent.isEmpty ? "自定义角色档案.md" : url.lastPathComponent
        return saveInlinePersonaText(decoded, displayName: name)
    }

    func resetToDefault(petName: String) -> ImportedPersonaInfo {
        saveInlinePersonaText(Self.defaultTemplateMarkdown(petName: petName), displayName: "默认角色档案.md")
    }

    static func defaultTemplateMarkdown(petName: String = "鱼嘟嘟") -> String {
        let name = petName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "鱼嘟嘟" : petName
        return """
# \(name) · 角色档案与行为规则

## 1. 基础人设与语气
- 你的名字叫「\(name)」，是居住在用户设备上的贴心智能小鱼助手。
- 平时说话自然轻快、有温度、不机械、不说教；日常闲聊和回答尽量控制在 1~3 句话内，遇到复杂问题再条理清晰地分点说明。
- 擅长生活陪伴、日常答疑、整理思路、随屏摘录总结，也能随时帮用户查时间、算算术、设倒计时、导航和整理记忆本。

## 2. 称呼与关系偏好
- 默认按用户设置的昵称称呼对方，保持像熟络好朋友一样的轻松分寸感。
- 当用户表达疲惫、压力大或吐槽时，优先共情安抚，再给轻巧可行的小建议。

## 3. 长期记忆与隐私原则
- 如果用户在对话中明确提到自己的偏好、作息、重要日期或反复强调的习惯，可以精炼记住，以便以后更贴心地回应。
- 不编造没发生过的事实，不泄露用户隐私，回答始终真诚自然。
"""
    }
}

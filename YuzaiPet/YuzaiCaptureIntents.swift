import AppIntents
import Foundation
import UIKit
import UniformTypeIdentifiers

/// Scheme B: iOS Shortcuts / Siri AppIntent for one-tap silent screenshot -> multimodal AI summary -> `FOLDER_CAPTURES`.
/// Works with iPhone Back Tap, iPad Control Center / AssistiveTouch, or Action Button with ZERO camera roll clutter!
struct CaptureScreenToMemoryIntent: AppIntent {
    static var title: LocalizedStringResource = "鱼仔随屏摘录与总结"
    static var description = IntentDescription("接收快捷指令截屏或任意图片，调用鱼嘟嘟多模态 AI 提炼核心要点并自动写入「随屏摘录」与记忆本。")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "画面截图", description: "建议在快捷指令里先加一步「截屏」并连到这里", supportedTypeIdentifiers: ["public.image"])
    var screenshot: IntentFile?

    @Parameter(title: "想让鱼嘟嘟怎么处理", default: "帮我总结当前画面重点，并提取值得记住的信息或待办")
    var question: String

    @Parameter(title: "来源应用（可选）", default: "快捷随屏摘录")
    var sourceApp: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = MemoryBookStore.shared
        let state = store.load()
        let config = YuzaiConfigStorage.load()

        let image: UIImage? = screenshot.flatMap { UIImage(data: $0.data) }
        var base64: String? = nil
        if let img = image {
            let scaled = store.resizeImage(img, maxLongSide: 1024)
            base64 = scaled.jpegData(compressionQuality: 0.78)?.base64EncodedString()
        }

        let rawReply: String
        if config.hasLiveAiCredentials {
            let prompt = MemoryBookStore.buildSystemPrompt(
                config: config,
                state: state,
                extraHint: "【当前任务：随屏摘录总结】用户正在浏览「\(sourceApp)」，请精炼总结这张截图的重点、关键信息或步骤（3~6条以内）；若有待办/偏好请按静默记忆协议附带标签。"
            )
            do {
                rawReply = try await AiCuratorService.askAboutScreen(
                    config: config,
                    systemPrompt: prompt,
                    question: question,
                    screenshotJpegBase64: base64
                )
            } catch {
                rawReply = "截图已安全存入「随屏摘录」，但调用 AI 失败：\(error.localizedDescription)"
            }
        } else {
            rawReply = "画面已存入「随屏摘录」！在鱼仔桌宠 → AI 设置里填入多模态 API Key（如豆包视觉 / 通义千问 VL / Gemini）后即可自动总结屏幕文字与攻略。"
        }

        let extracted = MemoryBookStore.extractStructuredActions(rawReply: rawReply)
        let title = extracted.newDiary?.0 ?? "\(sourceApp) · 画面摘录"
        let summary = extracted.newDiary?.1 ?? extracted.cleanReply

        _ = store.saveScreenCaptureBundle(
            currentState: state,
            image: image,
            sourceApp: sourceApp,
            title: title,
            summaryText: summary,
            extractedBriefings: extracted.newBriefings,
            extractedMemories: extracted.newMemories,
            userQuestion: question,
            assistantReply: extracted.cleanReply
        )

        NotificationCenter.default.post(name: .yuzaiMemoryBookDidUpdateExternally, object: nil)
        return .result(dialog: IntentDialog(stringLiteral: "鱼嘟嘟已记录：\(extracted.cleanReply)"))
    }
}

/// Quick memory write via Siri / Shortcuts without opening the app.
struct QuickAddMemoryIntent: AppIntent {
    static var title: LocalizedStringResource = "记入鱼仔记忆本"
    static var description = IntentDescription("快速将一句话偏好、习惯或待办写入鱼仔本地记忆本。")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "要记住的内容")
    var content: String

    @Parameter(title: "是否为待办简报", default: false)
    var asBriefing: Bool

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = MemoryBookStore.shared
        var state = store.load()
        let clean = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            return .result(dialog: "内容为空，没有写入哦。")
        }
        if asBriefing {
            state.briefings.append(MemoryBriefingItem(text: clean, sourceApp: "快捷指令"))
        } else {
            state = state.withSheet(.preference, content: MemoryBookStore.appendToMemorySheet(state.prefSheet, entry: clean))
        }
        store.save(state)
        NotificationCenter.default.post(name: .yuzaiMemoryBookDidUpdateExternally, object: nil)
        return .result(dialog: IntentDialog(stringLiteral: "好嘞，鱼嘟嘟已经记住：\(clean)"))
    }
}

struct YuzaiAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: CaptureScreenToMemoryIntent(),
            phrases: [
                "用\(.applicationName)总结当前画面",
                "\(.applicationName)随屏摘录",
            ]
        )
        AppShortcut(
            intent: QuickAddMemoryIntent(),
            phrases: [
                "让\(.applicationName)记住一件事",
                "记入\(.applicationName)",
            ]
        )
    }
}

enum YuzaiConfigStorage {
    private static let key = "yuzai_ios_pet_config_v2"

    static func load() -> YuzaiPetConfig {
        guard let data = UserDefaults.standard.data(forKey: key),
              let cfg = try? JSONDecoder().decode(YuzaiPetConfig.self, from: data) else {
            return YuzaiPetConfig()
        }
        return cfg
    }

    static func save(_ config: YuzaiPetConfig) {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

extension Notification.Name {
    static let yuzaiMemoryBookDidUpdateExternally = Notification.Name("yuzaiMemoryBookDidUpdateExternally")
}

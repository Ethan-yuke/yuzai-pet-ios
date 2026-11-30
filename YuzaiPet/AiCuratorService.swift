import Foundation

struct AiChatTurn {
    let role: String // "user" | "assistant"
    let content: String
}

/// 1:1 port of Android `AiCuratorService.kt` + `PetMindProtocol`:
/// - OpenAI-compatible & Gemini Native endpoint routing
/// - Multimodal vision payload (`image_url` JPEG Base64 / Gemini `inline_data`)
/// - Automatic vision -> text-only fallback + `max_tokens` adaptive cap retry
/// - `testConnection`, `chatWithMemoryBook`, `refineMemorySheet`, `askAboutScreen`
enum AiCuratorService {

    static func isNativeGenerateContentEndpoint(_ baseUrl: String) -> Bool {
        let lower = baseUrl.lowercased()
        return lower.contains(":generatecontent")
            || (lower.contains("generativelanguage.googleapis.com") && !lower.contains("/openai"))
    }

    static func resolveChatEndpoint(_ baseUrl: String) -> String {
        let clean = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let lower = clean.lowercased()
        if lower.hasSuffix("/chat/completions") || lower.hasSuffix("/completions") {
            return clean
        }
        return "\(clean)/chat/completions"
    }

    static func resolveGenerateContentEndpoint(baseUrl: String, model: String, apiKey: String) -> String {
        let clean = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.lowercased().contains(":generatecontent") {
            if clean.lowercased().contains("key=") { return clean }
            return clean.contains("?") ? "\(clean)&key=\(key)" : "\(clean)?key=\(key)"
        }
        let cleanModel = model.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "models/", with: "")
        return "\(clean)/models/\(cleanModel):generateContent?key=\(key)"
    }

    // MARK: - Public High-Level APIs

    static func testConnection(baseUrl: String, model: String, apiKey: String) async throws -> Int {
        let start = Date()
        _ = try await callModel(
            baseUrl: baseUrl,
            model: model,
            apiKey: apiKey,
            systemPrompt: "你是一个简洁的连通性测试助手。",
            history: [],
            userText: "请仅回复：OK",
            imageJpegBase64: nil,
            temperature: 0.2,
            maxTokens: 16
        )
        return max(1, Int(Date().timeIntervalSince(start) * 1000))
    }

    static func chatWithMemoryBook(
        config: YuzaiPetConfig,
        systemPrompt: String,
        history: [AiChatTurn],
        userMessage: String,
        imageJpegBase64: String? = nil
    ) async throws -> String {
        let hasImg = !(imageJpegBase64 ?? "").isEmpty
        do {
            return try await callModel(
                baseUrl: config.aiBaseUrl,
                model: config.aiModel,
                apiKey: config.aiApiKey,
                systemPrompt: systemPrompt,
                history: history,
                userText: userMessage,
                imageJpegBase64: hasImg ? imageJpegBase64 : nil,
                temperature: hasImg ? 0.7 : 0.75,
                maxTokens: 680
            )
        } catch {
            if hasImg && shouldFallbackFromVision(error) {
                let fallbackReply = try await callModel(
                    baseUrl: config.aiBaseUrl,
                    model: config.aiModel,
                    apiKey: config.aiApiKey,
                    systemPrompt: systemPrompt,
                    history: history,
                    userText: userMessage,
                    imageJpegBase64: nil,
                    temperature: 0.75,
                    maxTokens: 560
                )
                return fallbackReply + "\n（提示：当前模型暂不支持识图，图片已按单文件引用安全存入本机）"
            }
            throw error
        }
    }

    static func refineMemorySheet(config: YuzaiPetConfig, categoryTitle: String, rawSheet: String) async throws -> String {
        let prompt = """
你是用户的私人记忆整理助手。请把下面这份「\(categoryTitle)」笔记整理精炼：
1. 合并含义重复或过时的条目，保留全部有效信息，不编造新内容；
2. 每条控制在简洁的一句话内，严格输出按 1. 2. 3. 编号的纯文本清单；
3. 不要输出任何解释性前后缀、标题或 Emoji。
"""
        return try await callModel(
            baseUrl: config.aiBaseUrl,
            model: config.aiModel,
            apiKey: config.aiApiKey,
            systemPrompt: prompt,
            history: [],
            userText: rawSheet,
            imageJpegBase64: nil,
            temperature: 0.3,
            maxTokens: 560
        )
    }

    static func askAboutScreen(
        config: YuzaiPetConfig,
        systemPrompt: String,
        question: String,
        screenshotJpegBase64: String?
    ) async throws -> String {
        let hasImg = !(screenshotJpegBase64 ?? "").isEmpty
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "请帮我提炼这张屏幕画面的核心信息与要点；如果有值得记住的攻略/信息或待办，请按静默记忆协议一并输出。"
            : question
        do {
            return try await callModel(
                baseUrl: config.aiBaseUrl,
                model: config.aiModel,
                apiKey: config.aiApiKey,
                systemPrompt: systemPrompt,
                history: [],
                userText: q,
                imageJpegBase64: hasImg ? screenshotJpegBase64 : nil,
                temperature: 0.65,
                maxTokens: 480
            )
        } catch {
            if hasImg && shouldFallbackFromVision(error) {
                let textOnly = try await callModel(
                    baseUrl: config.aiBaseUrl,
                    model: config.aiModel,
                    apiKey: config.aiApiKey,
                    systemPrompt: systemPrompt,
                    history: [],
                    userText: q,
                    imageJpegBase64: nil,
                    temperature: 0.7,
                    maxTokens: 360
                )
                return "（提示：当前配置的模型暂不支持看图，以下仅基于文字回答）\n" + textOnly
            }
            throw error
        }
    }

    // MARK: - Core HTTP Transport

    private static func callModel(
        baseUrl: String,
        model: String,
        apiKey: String,
        systemPrompt: String,
        history: [AiChatTurn],
        userText: String,
        imageJpegBase64: String?,
        temperature: Double,
        maxTokens: Int?
    ) async throws -> String {
        let cleanBase = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanBase.lowercased().hasPrefix("https://") else {
            throw NSError(domain: "AiCurator", code: 400, userInfo: [NSLocalizedDescriptionKey: "为保障 API Key 安全，接口地址必须使用 https://"])
        }
        if isNativeGenerateContentEndpoint(cleanBase) {
            return try await callGeminiNative(
                baseUrl: cleanBase,
                model: model,
                apiKey: apiKey,
                systemPrompt: systemPrompt,
                history: history,
                userText: userText,
                imageJpegBase64: imageJpegBase64,
                temperature: temperature
            )
        }

        // Adaptive max_tokens retry loop (up to 2 tries)
        var currentMaxTokens = maxTokens
        for attempt in 0..<2 {
            do {
                return try await callOpenAICompatible(
                    baseUrl: cleanBase,
                    model: model,
                    apiKey: apiKey,
                    systemPrompt: systemPrompt,
                    history: history,
                    userText: userText,
                    imageJpegBase64: imageJpegBase64,
                    temperature: temperature,
                    maxTokens: currentMaxTokens
                )
            } catch {
                let msg = error.localizedDescription.lowercased()
                if attempt == 0 && (msg.contains("max_tokens") || msg.contains("max_completion_tokens")) {
                    currentMaxTokens = parseMaxTokensCap(from: error.localizedDescription)
                    continue
                }
                throw error
            }
        }
        throw NSError(domain: "AiCurator", code: 500, userInfo: [NSLocalizedDescriptionKey: "请求未能完成"])
    }

    private static func callOpenAICompatible(
        baseUrl: String,
        model: String,
        apiKey: String,
        systemPrompt: String,
        history: [AiChatTurn],
        userText: String,
        imageJpegBase64: String?,
        temperature: Double,
        maxTokens: Int?
    ) async throws -> String {
        let endpoint = resolveChatEndpoint(baseUrl)
        guard let url = URL(string: endpoint) else {
            throw NSError(domain: "AiCurator", code: 400, userInfo: [NSLocalizedDescriptionKey: "接口地址格式不正确"])
        }

        var messages: [[String: Any]] = [
            ["role": "system", "content": systemPrompt]
        ]
        for turn in history {
            messages.append(["role": turn.role, "content": turn.content])
        }
        if let b64 = imageJpegBase64, !b64.isEmpty {
            messages.append([
                "role": "user",
                "content": [
                    ["type": "text", "text": userText],
                    ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(b64)"]],
                ],
            ])
        } else {
            messages.append(["role": "user", "content": userText])
        }

        var payload: [String: Any] = [
            "model": model.trimmingCharacters(in: .whitespacesAndNewlines),
            "temperature": temperature,
            "messages": messages,
        ]
        if let mt = maxTokens {
            payload["max_tokens"] = mt
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 45
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(apiKey.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw NSError(domain: "AiCurator", code: status, userInfo: [NSLocalizedDescriptionKey: "HTTP \(status): \(body.prefix(240))"])
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let msg = choices.first?["message"] as? [String: Any] else {
            throw NSError(domain: "AiCurator", code: 502, userInfo: [NSLocalizedDescriptionKey: "模型返回格式异常"])
        }
        let content = (msg["content"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !content.isEmpty { return content }
        let reasoning = (msg["reasoning_content"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !reasoning.isEmpty { return reasoning }
        throw NSError(domain: "AiCurator", code: 502, userInfo: [NSLocalizedDescriptionKey: "模型返回了空内容"])
    }

    private static func callGeminiNative(
        baseUrl: String,
        model: String,
        apiKey: String,
        systemPrompt: String,
        history: [AiChatTurn],
        userText: String,
        imageJpegBase64: String?,
        temperature: Double
    ) async throws -> String {
        let endpoint = resolveGenerateContentEndpoint(baseUrl: baseUrl, model: model, apiKey: apiKey)
        guard let url = URL(string: endpoint) else {
            throw NSError(domain: "AiCurator", code: 400, userInfo: [NSLocalizedDescriptionKey: "Gemini 接口地址格式不正确"])
        }

        var contents: [[String: Any]] = []
        for turn in history {
            contents.append([
                "role": turn.role == "assistant" ? "model" : "user",
                "parts": [["text": turn.content]],
            ])
        }
        var userParts: [[String: Any]] = [["text": userText]]
        if let b64 = imageJpegBase64, !b64.isEmpty {
            userParts.append(["inline_data": ["mime_type": "image/jpeg", "data": b64]])
        }
        contents.append(["role": "user", "parts": userParts])

        let payload: [String: Any] = [
            "system_instruction": ["parts": [["text": systemPrompt]]],
            "contents": contents,
            "generationConfig": ["temperature": temperature],
        ]

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 45
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw NSError(domain: "AiCurator", code: status, userInfo: [NSLocalizedDescriptionKey: "HTTP \(status): \(body.prefix(240))"])
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]],
              let content = candidates.first?["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]],
              let text = parts.first?["text"] as? String else {
            throw NSError(domain: "AiCurator", code: 502, userInfo: [NSLocalizedDescriptionKey: "Gemini 返回了空内容"])
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func shouldFallbackFromVision(_ error: Error) -> Bool {
        let m = error.localizedDescription.lowercased()
        let keys = ["http 400", "http 422", "image", "vision", "multimodal", "unsupported", "content"]
        return keys.contains(where: { m.contains($0) })
    }

    private static func parseMaxTokensCap(from message: String) -> Int {
        if let rx = try? NSRegularExpression(pattern: #"\[\s*\d+\s*,\s*(\d+)\s*\]"#),
           let m = rx.firstMatch(in: message, range: NSRange(location: 0, length: (message as NSString).length)),
           m.numberOfRanges >= 2,
           let val = Int((message as NSString).substring(with: m.range(at: 1))) {
            return min(max(val, 256), 4096)
        }
        return 1024
    }

    // MARK: - Emotion Inference (PetMindProtocol)

    static func inferEmotion(from text: String) -> PetEmotion {
        let s = text.lowercased()
        if s.contains("困") || s.contains("晚安") || s.contains("睡觉") || s.contains("休息") { return .sleepy }
        if s.contains("哈哈") || s.contains("太棒") || s.contains("开心") || s.contains("恭喜") || s.contains("夸") { return .happy }
        if s.contains("辛苦") || s.contains("没关系") || s.contains("抱抱") || s.contains("别担心") { return .comfort }
        if s.contains("咦") || s.contains("居然") || s.contains("竟然") { return .surprised }
        return .neutral
    }
}

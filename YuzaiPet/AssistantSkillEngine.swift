import AVFoundation
import Foundation
import UIKit
import UserNotifications

struct LocalSkillOutcome {
    let reply: String
    let mood: PetAnimState
    let openExternalURL: URL?
    let newMemoryPref: String?
    let newBriefing: String?
    let triggerPiP: Bool?
}

/// 0ms local natural-language skill engine ported from Android `AssistantSkillEngine.kt` for iOS/iPadOS.
enum AssistantSkillEngine {
    private static let wakePrefixes = [
        "你好鱼嘟嘟", "嗨鱼嘟嘟", "嘿鱼嘟嘟", "你好于嘟嘟", "你好余嘟嘟",
        "鱼嘟嘟", "于嘟嘟", "余嘟嘟", "宇嘟嘟", "小鱼仔", "嘟嘟", "嘟",
    ]

    static func stripResidualWakeTail(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "，,。！？!? ")))
        for p in wakePrefixes {
            if s.hasPrefix(p) && s.count > p.count + 1 {
                s = String(s.dropFirst(p.count))
                break
            }
        }
        return s.trimmingCharacters(in: CharacterSet(charactersIn: "，,。 呀啊帮请"))
    }

    static func normalizeChineseDigits(_ input: String) -> String {
        let pairs: [(String, String)] = [
            ("二十九", "29"), ("二十八", "28"), ("二十七", "27"), ("二十六", "26"), ("二十五", "25"),
            ("二十四", "24"), ("二十三", "23"), ("二十二", "22"), ("二十一", "21"), ("二十", "20"),
            ("十九", "19"), ("十八", "18"), ("十七", "17"), ("十六", "16"), ("十五", "15"),
            ("十四", "14"), ("十三", "13"), ("十二", "12"), ("十一", "11"), ("十", "10"),
            ("九", "9"), ("八", "8"), ("七", "7"), ("六", "6"), ("五", "5"),
            ("四", "4"), ("三", "3"), ("二", "2"), ("两", "2"), ("一", "1"), ("零", "0"),
        ]
        var s = input
        for (k, v) in pairs { s = s.replacingOccurrences(of: k, with: v) }
        return s
    }

    @MainActor
    static func tryExecuteLocally(_ rawInput: String) -> LocalSkillOutcome? {
        let clean = stripResidualWakeTail(rawInput)
        let compact = clean.replacingOccurrences(of: #"[，,。！？!?\s]"#, with: "", options: .regularExpression)
        guard !compact.isEmpty else { return nil }

        // Compound multi-step requests delegate to LLM
        if compact.count >= 12 && (compact.contains("顺便") || compact.contains("然后") || compact.contains("并且") || compact.contains("再帮我")) {
            return nil
        }

        // 1. Date & Time
        if ["几点了", "现在几点", "今天几号", "今天星期几", "今天周几", "几月几号", "几月几日"].contains(where: { compact.contains($0) }) {
            let df = DateFormatter()
            df.locale = Locale(identifier: "zh_CN")
            df.dateFormat = "M月d日 EEEE HH:mm"
            return LocalSkillOutcome(reply: "现在是 \(df.string(from: Date()))。", mood: .idle, openExternalURL: nil, newMemoryPref: nil, newBriefing: nil, triggerPiP: nil)
        }

        // 2. Battery
        if compact.contains("电量") || compact.contains("多少电") || compact.contains("剩多少电") {
            UIDevice.current.isBatteryMonitoringEnabled = true
            let lvl = UIDevice.current.batteryLevel
            let pct = lvl >= 0 ? Int(round(lvl * 100)) : -1
            let stateText: String
            switch UIDevice.current.batteryState {
            case .charging: stateText = "正在充电中"
            case .full: stateText = "已经充满啦"
            default: stateText = "使用电池中"
            }
            let reply = pct >= 0 ? "当前电量 \(pct)%，\(stateText)。" : "当前设备电量状态：\(stateText)。"
            return LocalSkillOutcome(reply: reply, mood: pct >= 0 && pct < 20 ? .sleep : .happy, openExternalURL: nil, newMemoryPref: nil, newBriefing: nil, triggerPiP: nil)
        }

        // 3. Flashlight
        if compact.contains("手电") || compact.lowercased().contains("flashlight") {
            let result = toggleTorch()
            return LocalSkillOutcome(reply: result, mood: .happy, openExternalURL: nil, newMemoryPref: nil, newBriefing: nil, triggerPiP: nil)
        }

        // 4. PiP Floating toggle
        if compact.contains("画中画") || compact.contains("悬浮窗") || compact.contains("开启悬浮") {
            let off = compact.contains("关") || compact.contains("退出")
            return LocalSkillOutcome(
                reply: off ? "好的，已为你关闭画中画悬浮。" : "好嘞，正在为你开启画中画活体悬浮陪伴！",
                mood: .happy,
                openExternalURL: nil,
                newMemoryPref: nil,
                newBriefing: nil,
                triggerPiP: !off
            )
        }

        // 5. Simple Arithmetic
        if let mathReply = tryArithmetic(compact) {
            return LocalSkillOutcome(reply: mathReply, mood: .happy, openExternalURL: nil, newMemoryPref: nil, newBriefing: nil, triggerPiP: nil)
        }

        // 6. Countdown Timer (Local Notification)
        if compact.contains("倒计时") || compact.contains("后提醒") {
            if let outcome = tryScheduleTimer(clean) {
                return outcome
            }
        }

        // 7. Quick Memory Add (direct 0ms write)
        if !compact.contains("日程") && (clean.hasPrefix("记住") || clean.hasPrefix("帮我记住") || clean.hasPrefix("请记住")) {
            var fact = clean
            for prefix in ["帮我记住", "请记住", "记住"] where fact.hasPrefix(prefix) {
                fact = String(fact.dropFirst(prefix.count))
                break
            }
            fact = fact.trimmingCharacters(in: CharacterSet(charactersIn: "，,:：一下 "))
            if fact.count >= 2 {
                return LocalSkillOutcome(
                    reply: "好嘞，已经悄悄写进「个人偏好」记忆纸页：\(fact)",
                    mood: .happy,
                    openExternalURL: nil,
                    newMemoryPref: fact,
                    newBriefing: nil,
                    triggerPiP: nil
                )
            }
        }

        // 8. Apple Maps Navigation
        if let navTarget = extractFirstMatch(#"(?:帮我|请)?(?:打开地图)?(?:导航|导行|路线|带我)[去到]\s*([^，。,.！？!?]{1,28})"#, in: clean) {
            let encoded = navTarget.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? navTarget
            let url = URL(string: "maps://?q=\(encoded)")
            return LocalSkillOutcome(reply: "正在为你打开地图导航去「\(navTarget)」。", mood: .walk, openExternalURL: url, newMemoryPref: nil, newBriefing: nil, triggerPiP: nil)
        }

        // 9. Web Search
        if let query = extractFirstMatch(#"^(?:帮我|请)?(?:网上|上网|网页)?(?:搜索|搜一下|搜一搜|查一下)\s*(.+)$"#, in: clean),
           query.count <= 40, !query.contains("电量"), !query.contains("日程") {
            let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
            let url = URL(string: "https://www.bing.com/search?q=\(encoded)")
            return LocalSkillOutcome(reply: "正在为你搜索「\(query)」。", mood: .happy, openExternalURL: url, newMemoryPref: nil, newBriefing: nil, triggerPiP: nil)
        }

        return nil
    }

    private static func tryArithmetic(_ compact: String) -> String? {
        var s = normalizeChineseDigits(compact)
        s = s.replacingOccurrences(of: "加上", with: "+")
            .replacingOccurrences(of: "加", with: "+")
            .replacingOccurrences(of: "减去", with: "-")
            .replacingOccurrences(of: "减", with: "-")
            .replacingOccurrences(of: "乘以", with: "*")
            .replacingOccurrences(of: "乘", with: "*")
            .replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "除以", with: "/")
            .replacingOccurrences(of: "除", with: "/")
            .replacingOccurrences(of: "÷", with: "/")
        guard let rx = try? NSRegularExpression(pattern: #"(\d+(?:\.\d+)?)\s*([+\-*/])\s*(\d+(?:\.\d+)?)"#),
              let m = rx.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)),
              m.numberOfRanges >= 4 else { return nil }
        let ns = s as NSString
        guard let a = Double(ns.substring(with: m.range(at: 1))),
              let b = Double(ns.substring(with: m.range(at: 3))) else { return nil }
        let op = ns.substring(with: m.range(at: 2))
        if op == "/" && abs(b) < 1e-9 { return "除数不能为 0 哦。" }
        let res: Double
        switch op {
        case "+": res = a + b
        case "-": res = a - b
        case "*": res = a * b
        default: res = a / b
        }
        let formatted = floor(res) == res ? String(format: "%.0f", res) : String(format: "%.2f", res)
        return "算出来是 \(formatted)。"
    }

    private static func tryScheduleTimer(_ text: String) -> LocalSkillOutcome? {
        let norm = normalizeChineseDigits(text)
        var totalSeconds = 0
        if let h = extractFirstMatch(#"(\d+)\s*(?:个)?小时"#, in: norm), let v = Int(h) { totalSeconds += v * 3600 }
        if let m = extractFirstMatch(#"(\d+)\s*分钟?"#, in: norm), let v = Int(m) { totalSeconds += v * 60 }
        if let s = extractFirstMatch(#"(\d+)\s*秒钟?"#, in: norm), let v = Int(s) { totalSeconds += v }
        guard totalSeconds >= 5, totalSeconds <= 86_400 else { return nil }

        let label = extractFirstMatch(#"(?:提醒我|提醒)\s*(.{1,18})"#, in: text) ?? "倒计时结束啦"
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "🐟 鱼嘟嘟提醒"
            content.body = label
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(totalSeconds), repeats: false)
            let req = UNNotificationRequest(identifier: "yuzai_timer_\(UUID().uuidString)", content: content, trigger: trigger)
            center.add(req)
        }
        let desc = totalSeconds >= 60 ? "\(totalSeconds / 60) 分钟" : "\(totalSeconds) 秒"
        return LocalSkillOutcome(
            reply: "已设好 \(desc)后的本地提醒：「\(label)」，到点我会通知你。",
            mood: .happy,
            openExternalURL: nil,
            newMemoryPref: nil,
            newBriefing: "\(desc)后提醒：\(label)",
            triggerPiP: nil
        )
    }

    private static func toggleTorch() -> String {
        guard let device = AVCaptureDevice.default(for: .video), device.hasTorch else {
            return "当前设备没有可用的闪光灯手电筒哦。"
        }
        do {
            try device.lockForConfiguration()
            let nextOn = device.torchMode != .on
            device.torchMode = nextOn ? .on : .off
            device.unlockForConfiguration()
            return nextOn ? "已为你打开手电筒。" : "已为你关闭手电筒。"
        } catch {
            return "手电筒切换失败：\(error.localizedDescription)"
        }
    }

    private static func extractFirstMatch(_ pattern: String, in text: String) -> String? {
        guard let rx = try? NSRegularExpression(pattern: pattern),
              let m = rx.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)),
              m.numberOfRanges >= 2 else { return nil }
        return (text as NSString).substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

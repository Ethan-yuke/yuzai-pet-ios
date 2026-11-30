import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Widget Local Interactive State (Works 100% on Free Apple ID without paid App Group restrictions)

enum WidgetPetMood: String, CaseIterable {
    case idle, happy, music, sleep

    var label: String {
        switch self {
        case .idle: return "乖巧待机"
        case .happy: return "开心雀跃"
        case .music: return "听歌摇摆"
        case .sleep: return "安静小憩"
        }
    }

    var next: WidgetPetMood {
        let all = Self.allCases
        let idx = all.firstIndex(of: self) ?? 0
        return all[(idx + 1) % all.count]
    }
}

enum WidgetPetStateStore {
    private static let moodKey = "widget_pet_mood_v1"
    private static let countKey = "widget_pet_count_v1"
    private static let quoteKey = "widget_pet_quote_v1"

    static func load() -> (mood: WidgetPetMood, count: Int, quote: String) {
        let d = UserDefaults.standard
        let mood = WidgetPetMood(rawValue: d.string(forKey: moodKey) ?? "") ?? .idle
        let count = d.integer(forKey: countKey)
        let quote = d.string(forKey: quoteKey) ?? "我在主屏陪着你呀，点我随时开聊～"
        return (mood, count, quote)
    }

    static func tapPet() {
        let d = UserDefaults.standard
        let nextCount = d.integer(forKey: countKey) + 1
        let lines = [
            "摸摸鱼头，万事不愁 ✨",
            "今天也要元气满满呀！",
            "我在主屏一直守着你的记忆本～",
            "噗噜噜～点右下角按钮可以直接找我说话哦",
        ]
        d.set(WidgetPetMood.happy.rawValue, forKey: moodKey)
        d.set(nextCount, forKey: countKey)
        d.set(lines[nextCount % lines.count], forKey: quoteKey)
    }

    static func cycleMood() {
        let d = UserDefaults.standard
        let current = WidgetPetMood(rawValue: d.string(forKey: moodKey) ?? "") ?? .idle
        let next = current.next
        let map: [WidgetPetMood: String] = [
            .idle: "正在主屏乖乖等你解锁～",
            .happy: "开心转圈圈 ✨",
            .music: "放首轻音乐陪你 🎵",
            .sleep: "先打个小盹 zzZ",
        ]
        d.set(next.rawValue, forKey: moodKey)
        d.set(map[next] ?? "", forKey: quoteKey)
    }
}

@available(iOS 17.0, *)
struct WidgetPatPetIntent: AppIntent {
    static var title: LocalizedStringResource = "摸摸鱼嘟嘟"
    func perform() async throws -> some IntentResult {
        WidgetPetStateStore.tapPet()
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

@available(iOS 17.0, *)
struct WidgetCycleMoodIntent: AppIntent {
    static var title: LocalizedStringResource = "切换鱼嘟嘟表情"
    func perform() async throws -> some IntentResult {
        WidgetPetStateStore.cycleMood()
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

// MARK: - Timeline Provider

struct YuzaiWidgetEntry: TimelineEntry {
    let date: Date
    let mood: WidgetPetMood
    let patCount: Int
    let quote: String
}

struct YuzaiWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> YuzaiWidgetEntry {
        YuzaiWidgetEntry(date: Date(), mood: .idle, patCount: 1, quote: "我在主屏陪着你呀～")
    }

    func getSnapshot(in context: Context, completion: @escaping (YuzaiWidgetEntry) -> Void) {
        let s = WidgetPetStateStore.load()
        completion(YuzaiWidgetEntry(date: Date(), mood: s.mood, patCount: s.count, quote: s.quote))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<YuzaiWidgetEntry>) -> Void) {
        let s = WidgetPetStateStore.load()
        let entry = YuzaiWidgetEntry(date: Date(), mood: s.mood, patCount: s.count, quote: s.quote)
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date().addingTimeInterval(1800)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }
}

// MARK: - Vector Yududu Artwork for Widget

struct WidgetYududuIllustration: View {
    let mood: WidgetPetMood

    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height) / 110.0
            ctx.translateBy(x: size.width / 2, y: size.height / 2 + 2 * s)
            ctx.scaleBy(x: s, y: s)

            let outline = Color(red: 0.24, green: 0.30, blue: 0.34)
            let bodyColor = Color(red: 0.56, green: 0.68, blue: 0.74)
            let finColor = Color(red: 0.49, green: 0.61, blue: 0.67)
            let bellyColor = Color(red: 0.95, green: 0.93, blue: 0.88)
            let blushColor = Color(red: 0.95, green: 0.64, blue: 0.50).opacity(0.72)

            // Tail
            var tail = Path()
            tail.move(to: CGPoint(x: 28, y: 12))
            tail.addQuadCurve(to: CGPoint(x: 50, y: 4), control: CGPoint(x: 45, y: -4))
            tail.addQuadCurve(to: CGPoint(x: 48, y: 24), control: CGPoint(x: 44, y: 14))
            tail.addQuadCurve(to: CGPoint(x: 26, y: 22), control: CGPoint(x: 38, y: 28))
            tail.closeSubpath()
            ctx.fill(tail, with: .color(finColor))
            ctx.stroke(tail, with: .color(outline), lineWidth: 2.4)

            // Body
            let bodyRect = CGRect(x: -36, y: -42, width: 72, height: 82)
            ctx.fill(Path(ellipseIn: bodyRect), with: .color(bodyColor))
            ctx.stroke(Path(ellipseIn: bodyRect), with: .color(outline), lineWidth: 2.8)

            // Belly
            ctx.fill(Path(ellipseIn: CGRect(x: -24, y: 0, width: 48, height: 35)), with: .color(bellyColor))

            // Blush
            ctx.fill(Path(ellipseIn: CGRect(x: -29, y: -1, width: 13, height: 9)), with: .color(blushColor))
            ctx.fill(Path(ellipseIn: CGRect(x: 16, y: -1, width: 13, height: 9)), with: .color(blushColor))

            // Eyes
            if mood == .happy {
                for ex in [-13.0, 13.0] {
                    var arc = Path()
                    arc.move(to: CGPoint(x: ex - 7, y: -8))
                    arc.addQuadCurve(to: CGPoint(x: ex + 7, y: -8), control: CGPoint(x: ex, y: -16))
                    ctx.stroke(arc, with: .color(outline), style: StrokeStyle(lineWidth: 2.8, lineCap: .round))
                }
            } else if mood == .sleep {
                for ex in [-13.0, 13.0] {
                    var arc = Path()
                    arc.move(to: CGPoint(x: ex - 7, y: -9))
                    arc.addQuadCurve(to: CGPoint(x: ex + 7, y: -9), control: CGPoint(x: ex, y: -4))
                    ctx.stroke(arc, with: .color(outline), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                }
            } else {
                for ex in [-13.0, 13.0] {
                    let sclera = Path(ellipseIn: CGRect(x: ex - 9, y: -18, width: 18, height: 17))
                    ctx.fill(sclera, with: .color(Color(red: 1, green: 0.99, blue: 0.97)))
                    ctx.stroke(sclera, with: .color(outline), lineWidth: 2)
                    ctx.fill(Path(ellipseIn: CGRect(x: ex - 4.5, y: -13, width: 9.5, height: 9.5)), with: .color(Color(red: 0.15, green: 0.20, blue: 0.22)))
                    ctx.fill(Path(ellipseIn: CGRect(x: ex - 1.5, y: -12, width: 3.2, height: 3.2)), with: .color(.white))
                }
            }

            // Smile
            var smile = Path()
            smile.move(to: CGPoint(x: -5, y: 1))
            smile.addQuadCurve(to: CGPoint(x: 5, y: 1), control: CGPoint(x: 0, y: mood == .happy ? 7 : 5))
            ctx.stroke(smile, with: .color(outline), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))

            // Cord + Gold Gear
            var cord = Path()
            cord.move(to: CGPoint(x: -32, y: -2))
            cord.addQuadCurve(to: CGPoint(x: 32, y: -2), control: CGPoint(x: 0, y: 22))
            ctx.stroke(cord, with: .color(Color(red: 0.29, green: 0.18, blue: 0.15)), lineWidth: 2.1)

            let gear = Path(ellipseIn: CGRect(x: -8, y: 8, width: 16, height: 16))
            ctx.fill(gear, with: .color(Color(red: 0.88, green: 0.72, blue: 0.38)))
            ctx.stroke(gear, with: .color(Color(red: 0.43, green: 0.30, blue: 0.12)), lineWidth: 1.6)
            ctx.fill(Path(ellipseIn: CGRect(x: -3, y: 13, width: 6, height: 6)), with: .color(bellyColor))
        }
    }
}

// MARK: - Widget View (Small & Medium)

struct YuzaiPetWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    let entry: YuzaiWidgetEntry

    private var accent: Color {
        scheme == .dark ? Color(red: 0.49, green: 0.62, blue: 0.97) : Color(red: 0.23, green: 0.40, blue: 0.96)
    }

    var body: some View {
        Group {
            if family == .systemSmall {
                smallLayout
            } else {
                mediumLayout
            }
        }
        .yuzaiWidgetContainerBackground(isDark: scheme == .dark)
    }

    private var smallLayout: some View {
        VStack(spacing: 6) {
            HStack {
                Text("鱼嘟嘟")
                    .font(.system(size: 12, weight: .bold))
                Spacer()
                Text(entry.mood.label)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }
            WidgetYududuIllustration(mood: entry.mood)
                .frame(width: 68, height: 68)
            HStack(spacing: 6) {
                Link(destination: URL(string: "yuzaipet://chat")!) {
                    Text("💬 聊")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(accent, in: Capsule())
                }
                Link(destination: URL(string: "yuzaipet://voice")!) {
                    Text("🎙️ 说")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(accent.opacity(0.14), in: Capsule())
                }
            }
        }
        .padding(2)
    }

    private var mediumLayout: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                WidgetYududuIllustration(mood: entry.mood)
                    .frame(width: 76, height: 76)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("鱼嘟嘟 · 主屏陪伴")
                            .font(.system(size: 13.5, weight: .bold))
                        Spacer()
                        Text("摸头 \(entry.patCount)")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(accent.opacity(0.14), in: Capsule())
                    }
                    Text(entry.quote)
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
            }

            HStack(spacing: 7) {
                if #available(iOS 17.0, *) {
                    Button(intent: WidgetPatPetIntent()) {
                        Text("✨ 摸鱼头")
                            .font(.system(size: 11.5, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button(intent: WidgetCycleMoodIntent()) {
                        Text("🎵 换表情")
                            .font(.system(size: 11.5, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Link(destination: URL(string: "yuzaipet://chat")!) {
                    Text("💬 对话")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(accent, in: Capsule())
                }

                Link(destination: URL(string: "yuzaipet://voice")!) {
                    Text("🎙️ 语音")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(accent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(accent.opacity(0.14), in: Capsule())
                }
            }
        }
        .padding(2)
    }
}

private extension View {
    @ViewBuilder
    func yuzaiWidgetContainerBackground(isDark: Bool) -> some View {
        let bg = isDark ? Color(red: 0.11, green: 0.11, blue: 0.13) : Color(red: 0.98, green: 0.98, blue: 0.99)
        if #available(iOS 17.0, *) {
            self.containerBackground(bg, for: .widget)
        } else {
            self.padding(12).background(bg)
        }
    }
}

struct YuzaiPetWidget: Widget {
    let kind: String = "YuzaiPetWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: YuzaiWidgetProvider()) { entry in
            YuzaiPetWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("鱼仔桌宠 · 主屏陪伴")
        .description("把鱼嘟嘟钉在主屏幕上，原位摸鱼头换表情，一键直达文字或语音对话。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct YuzaiPetWidgetBundle: WidgetBundle {
    var body: some Widget {
        YuzaiPetWidget()
    }
}

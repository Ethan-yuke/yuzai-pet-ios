import SwiftUI
import UniformTypeIdentifiers

/// Exact 1:1 port of Android `MemoryBookOverlay.kt` Ink & Paper (Light) and Ink & Charcoal (Dark) color palette.
struct MemoryBookPalette {
    let isDark: Bool
    let canvas: Color
    let surface: Color
    let surfaceSubtle: Color
    let bubbleUser: Color
    let ink: Color
    let inkBody: Color
    let inkSecondary: Color
    let inkMuted: Color
    let accent: Color
    let accentSoft: Color
    let accentBorder: Color
    let accentOn: Color
    let hairline: Color
    let border: Color
    let sendIdleBg: Color
    let sendIdleIcon: Color
    let danger: Color
    let dangerSoft: Color
    let scrim: Color
    let toastBg: Color
    let toastInk: Color

    static let light = MemoryBookPalette(
        isDark: false,
        canvas: Color(hex: 0xFAFAFC),
        surface: Color(hex: 0xFFFFFF),
        surfaceSubtle: Color(hex: 0xF4F5F7),
        bubbleUser: Color(hex: 0xE9ECEF),
        ink: Color(hex: 0x18191B),
        inkBody: Color(hex: 0x22252A),
        inkSecondary: Color(hex: 0x5A606D),
        inkMuted: Color(hex: 0x8F94A0),
        accent: Color(hex: 0x3B66F5),
        accentSoft: Color(hex: 0xEEF3FF),
        accentBorder: Color(hex: 0x3B66F5).opacity(0.22),
        accentOn: Color(hex: 0xFFFFFF),
        hairline: Color.black.opacity(0.06),
        border: Color(hex: 0xE5E8ED),
        sendIdleBg: Color(hex: 0xE8EAEE),
        sendIdleIcon: Color(hex: 0x9AA0AC),
        danger: Color(hex: 0xBA1A1A),
        dangerSoft: Color(hex: 0xFEF2F2),
        scrim: Color(hex: 0x0F1219).opacity(0.22),
        toastBg: Color(hex: 0x18191B),
        toastInk: Color(hex: 0xFFFFFF)
    )

    static let dark = MemoryBookPalette(
        isDark: true,
        canvas: Color(hex: 0x121315),
        surface: Color(hex: 0x1B1D21),
        surfaceSubtle: Color(hex: 0x22252B),
        bubbleUser: Color(hex: 0x272A32),
        ink: Color(hex: 0xF2F1EC),
        inkBody: Color(hex: 0xE5E4DF),
        inkSecondary: Color(hex: 0xA1A6B2),
        inkMuted: Color(hex: 0x767B87),
        accent: Color(hex: 0x7C9EF8),
        accentSoft: Color(hex: 0x7C9EF8).opacity(0.14),
        accentBorder: Color(hex: 0x7C9EF8).opacity(0.28),
        accentOn: Color(hex: 0x101318),
        hairline: Color.white.opacity(0.06),
        border: Color.white.opacity(0.08),
        sendIdleBg: Color(hex: 0x2A2E36),
        sendIdleIcon: Color(hex: 0x686E7A),
        danger: Color(hex: 0xF87171),
        dangerSoft: Color(hex: 0xF87171).opacity(0.14),
        scrim: Color.black.opacity(0.53),
        toastBg: Color(hex: 0x2A2E36),
        toastInk: Color(hex: 0xF2F1EC)
    )

    static func resolve(override: Bool?, systemScheme: ColorScheme) -> MemoryBookPalette {
        let dark = override ?? (systemScheme == .dark)
        return dark ? .dark : .light
    }
}

extension Color {
    init(hex: UInt32) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}

/// Reusable FileDocument wrapper for SwiftUI `.fileExporter` (JSON / ZIP / Markdown export).
struct YuzaiExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .zip, .plainText, .data] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

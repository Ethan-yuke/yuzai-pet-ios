import SwiftUI

@main
struct YuzaiPetApp: App {
    @StateObject private var store = PetStore()

    var body: some Scene {
        WindowGroup {
            TabView {
                PetStageView()
                    .tabItem {
                        Label("陪伴屋", systemImage: "fish.fill")
                    }
                MemoryAndChatView()
                    .tabItem {
                        Label("记忆与对话", systemImage: "book.closed.fill")
                    }
                ThemeAndSettingsView()
                    .tabItem {
                        Label("主题与设置", systemImage: "slider.horizontal.3")
                    }
            }
            .environmentObject(store)
            .tint(store.currentTheme.accent)
            .preferredColorScheme(store.currentTheme.isDark ? .dark : .light)
        }
    }
}

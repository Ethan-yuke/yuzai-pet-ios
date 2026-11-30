import SwiftUI

@main
struct YuzaiPetApp: App {
    @StateObject private var vm = YuzaiAppViewModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ZStack {
                // Invisible PiP display-layer host so iOS permits Picture-in-Picture from any screen
                PiPHostView(displayLayer: vm.pipController.displayLayer)
                    .frame(width: 120, height: 80)
                    .opacity(0.01)
                    .allowsHitTesting(false)

                MemoryBookRootView()
                    .environmentObject(vm)
            }
            .onOpenURL { url in
                vm.handleDeepLink(url)
            }
            .onChange(of: scenePhase) { newPhase in
                switch newPhase {
                case .active:
                    vm.reloadFromDisk()
                    vm.checkClipboardForCapture()
                case .background:
                    // Strict iOS compliance: immediately release microphone when leaving foreground
                    vm.voiceEngine.releaseMicOnBackground()
                    if !vm.config.keepVoicePlayingOnAutoHide {
                        vm.voiceEngine.stopSpeaking()
                    }
                default:
                    break
                }
            }
        }
    }
}

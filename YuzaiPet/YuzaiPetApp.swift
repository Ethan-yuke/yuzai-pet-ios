import SwiftUI

@main
struct YuzaiPetApp: App {
    @StateObject private var vm = YuzaiAppViewModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ZStack(alignment: .bottomTrailing) {
                MemoryBookRootView()
                    .environmentObject(vm)

                // Visible on-screen mini PiP source layer (alpha = 1.0, top of window)
                // Required by iOS SpringBoard so AVPictureInPictureController starts reliably & floats over other apps
                PiPHostView(controller: vm.pipController)
                    .frame(width: 54, height: 36)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.12), lineWidth: 0.8))
                    .shadow(color: .black.opacity(0.14), radius: 4, y: 2)
                    .padding(.trailing, 14)
                    .padding(.bottom, 74)
                    .onTapGesture {
                        vm.pipController.togglePiP()
                    }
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

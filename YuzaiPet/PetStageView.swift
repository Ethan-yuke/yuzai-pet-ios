import Combine
import Lottie
import SwiftUI

struct LottiePetView: UIViewRepresentable {
    let stateName: String
    let isPaused: Bool

    func makeUIView(context: Context) -> UIView {
        let container = UIView(frame: .zero)
        container.backgroundColor = .clear
        let animView = LottieAnimationView()
        animView.contentMode = .scaleAspectFit
        animView.loopMode = .loop
        animView.backgroundBehavior = .pauseAndRestore
        animView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(animView)
        NSLayoutConstraint.activate([
            animView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            animView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            animView.topAnchor.constraint(equalTo: container.topAnchor),
            animView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        context.coordinator.animView = animView
        loadAnimation(name: stateName, into: animView, coordinator: context.coordinator)
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        guard let animView = context.coordinator.animView else { return }
        if context.coordinator.loadedName != stateName {
            loadAnimation(name: stateName, into: animView, coordinator: context.coordinator)
        }
        if isPaused {
            if animView.isAnimationPlaying { animView.pause() }
        } else if !animView.isAnimationPlaying {
            animView.play()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var animView: LottieAnimationView?
        var loadedName: String = ""
    }

    private func loadAnimation(name: String, into view: LottieAnimationView, coordinator: Coordinator) {
        let anim = LottieAnimation.named(name)
            ?? LottieAnimation.named(name, bundle: .main, subdirectory: "Resources/Lottie")
            ?? LottieAnimation.named(name, bundle: .main, subdirectory: "Lottie")
        view.animation = anim
        coordinator.loadedName = name
        if !isPaused {
            view.play()
        }
    }
}

struct PetStageView: View {
    @EnvironmentObject private var vm: YuzaiAppViewModel
    @Environment(\.scenePhase) private var scenePhase
    let palette: MemoryBookPalette

    @State private var petPos: CGPoint = .zero
    @State private var positioned = false
    @State private var isDragging = false
    @State private var facingRight = false
    @State private var roamDirX: CGFloat = 1
    @State private var roamDirY: CGFloat = 0.25

    private let roamTimer = Timer.publish(every: 0.033, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 12) {
            // Top Controls: Roaming + One-Tap PiP Floating
            HStack(spacing: 8) {
                if vm.pipController.isPiPSupported {
                    Button {
                        vm.pipController.togglePiP()
                    } label: {
                        Label(
                            vm.pipController.isPiPActive ? "关闭画中画" : "开启画中画悬浮",
                            systemImage: vm.pipController.isPiPActive ? "pip.exit" : "pip.enter"
                        )
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(palette.accentOn)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .background(palette.accent, in: Capsule())
                    }
                }

                Toggle(isOn: $vm.config.roamingEnabled) {
                    Text("自由漫游")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(palette.ink)
                }
                .toggleStyle(.button)
                .tint(palette.accent)

                Spacer()

                Button {
                    vm.section = .chat
                    vm.focusComposerTrigger += 1
                } label: {
                    Label("去聊天", systemImage: "bubble.left.fill")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(palette.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(palette.accentSoft, in: Capsule())
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)

            // Speech Bubble
            HStack(alignment: .top, spacing: 8) {
                Text(vm.bubbleText)
                    .font(.system(size: 14))
                    .foregroundColor(palette.inkBody)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if vm.voiceEngine.isSpeaking {
                    Button {
                        vm.voiceEngine.stopSpeaking()
                    } label: {
                        Image(systemName: "speaker.slash.fill")
                            .foregroundColor(palette.accent)
                    }
                }
            }
            .padding(14)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(palette.border, lineWidth: 1))
            .padding(.horizontal, 16)

            // Interactive Roaming Stage
            GeometryReader { geo in
                let petSize: CGFloat = min(geo.size.width, geo.size.height) > 480 ? 190 : 160
                let pad: CGFloat = petSize / 2 + 12

                ZStack {
                    LottiePetView(
                        stateName: vm.currentState.rawValue,
                        isPaused: scenePhase != .active
                    )
                    .frame(width: petSize, height: petSize)
                    .scaleEffect(x: facingRight ? -1 : 1, y: 1)
                    .shadow(color: .black.opacity(palette.isDark ? 0.32 : 0.12), radius: 14, y: 8)
                    .position(positioned ? petPos : CGPoint(x: geo.size.width / 2, y: geo.size.height * 0.52))
                    .gesture(
                        DragGesture(minimumDistance: 8)
                            .onChanged { value in
                                isDragging = true
                                let clampedX = min(max(value.location.x, pad), max(pad, geo.size.width - pad))
                                let clampedY = min(max(value.location.y, pad), max(pad, geo.size.height - pad))
                                facingRight = value.translation.width > 6
                                petPos = CGPoint(x: clampedX, y: clampedY)
                            }
                            .onEnded { _ in isDragging = false }
                    )
                    .onTapGesture {
                        vm.triggerTapGreeting()
                    }
                }
                .onAppear {
                    if !positioned {
                        petPos = CGPoint(x: geo.size.width / 2, y: geo.size.height * 0.52)
                        positioned = true
                    }
                }
                .onReceive(roamTimer) { _ in
                    guard scenePhase == .active,
                          vm.config.roamingEnabled,
                          !isDragging,
                          !vm.voiceEngine.isSpeaking,
                          vm.currentState != .sleep,
                          vm.currentState != .happy,
                          geo.size.width > petSize + 24 else { return }

                    if vm.currentState != .walk {
                        vm.currentState = .walk
                    }
                    var nx = petPos.x + roamDirX * 1.45
                    var ny = petPos.y + roamDirY * 0.55
                    if nx >= geo.size.width - pad {
                        nx = geo.size.width - pad; roamDirX = -1
                    } else if nx <= pad {
                        nx = pad; roamDirX = 1
                    }
                    if ny >= geo.size.height - pad {
                        ny = geo.size.height - pad; roamDirY = -abs(roamDirY)
                    } else if ny <= pad {
                        ny = pad; roamDirY = abs(roamDirY)
                    }
                    facingRight = roamDirX > 0
                    petPos = CGPoint(x: nx, y: ny)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // 6 Action Chips + Quick Voice Button
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button {
                        vm.startOrStopVoiceInput()
                    } label: {
                        Label(vm.voiceEngine.isListening ? "停止说话" : "按我说话", systemImage: vm.voiceEngine.isListening ? "stop.fill" : "mic.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(vm.voiceEngine.isListening ? palette.danger : palette.accent, in: Capsule())
                    }

                    ForEach(PetAnimState.allCases) { st in
                        Button {
                            if st != .walk { vm.config.roamingEnabled = false }
                            vm.currentState = st
                        } label: {
                            Text("\(st.emoji) \(st.label)")
                                .font(.system(size: 12.5, weight: .medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    vm.currentState == st ? palette.accent : palette.surface,
                                    in: Capsule()
                                )
                                .foregroundColor(vm.currentState == st ? palette.accentOn : palette.ink)
                                .overlay(Capsule().stroke(vm.currentState == st ? .clear : palette.border, lineWidth: 1))
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
            }
        }
        .background(palette.canvas)
    }
}

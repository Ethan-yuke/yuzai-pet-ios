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
    @EnvironmentObject private var store: PetStore
    @Environment(\.scenePhase) private var scenePhase

    @State private var petPos: CGPoint = .zero
    @State private var positioned = false
    @State private var isDragging = false
    @State private var facingRight = false
    @State private var roamDirX: CGFloat = 1
    @State private var roamDirY: CGFloat = 0.25
    @State private var quickInput: String = ""

    private let roamTimer = Timer.publish(every: 0.033, on: .main, in: .common).autoconnect()

    var body: some View {
        let theme = store.currentTheme
        ZStack {
            LinearGradient(
                colors: [theme.bgTop, theme.bgBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 12) {
                // Top Header Bar
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("🐟 \(store.config.petName) · 陪伴屋")
                            .font(.headline.bold())
                            .foregroundColor(theme.isDark ? .white : .primary)
                        Text(store.config.shouldUseLiveApi ? "AI 大脑已连接 (\(store.config.model))" : "免 Key 演示模式 · 6 套 Lottie 活体动作")
                            .font(.caption)
                            .foregroundColor(theme.isDark ? .white.opacity(0.7) : .secondary)
                    }
                    Spacer()
                    Toggle(isOn: $store.config.roamingEnabled) {
                        Text("自由漫游")
                            .font(.caption.bold())
                            .foregroundColor(theme.isDark ? .white : .primary)
                    }
                    .toggleStyle(.button)
                    .tint(theme.accent)
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)

                // Speech Bubble
                HStack(alignment: .top, spacing: 8) {
                    Text(store.bubbleText)
                        .font(.subheadline)
                        .foregroundColor(theme.isDark ? .white : .primary)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if store.isSpeaking {
                        Button {
                            store.stopSpeaking()
                        } label: {
                            Image(systemName: "speaker.slash.fill")
                                .foregroundColor(theme.accent)
                        }
                    }
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(.horizontal, 18)

                // Interactive Roaming Stage
                GeometryReader { geo in
                    let petSize: CGFloat = min(geo.size.width, geo.size.height) > 500 ? 185 : 155
                    let pad: CGFloat = petSize / 2 + 12

                    ZStack {
                        LottiePetView(
                            stateName: store.currentState.rawValue,
                            isPaused: scenePhase != .active
                        )
                        .frame(width: petSize, height: petSize)
                        .scaleEffect(x: facingRight ? -1 : 1, y: 1)
                        .shadow(color: .black.opacity(0.12), radius: 14, y: 8)
                        .position(positioned ? petPos : CGPoint(x: geo.size.width / 2, y: geo.size.height * 0.55))
                        .gesture(
                            DragGesture()
                                .onChanged { value in
                                    isDragging = true
                                    let clampedX = min(max(value.location.x, pad), max(pad, geo.size.width - pad))
                                    let clampedY = min(max(value.location.y, pad), max(pad, geo.size.height - pad))
                                    facingRight = value.translation.width > 6
                                    petPos = CGPoint(x: clampedX, y: clampedY)
                                }
                                .onEnded { _ in
                                    isDragging = false
                                }
                        )
                        .onTapGesture {
                            store.triggerTapGreeting()
                        }
                    }
                    .onAppear {
                        if !positioned {
                            petPos = CGPoint(x: geo.size.width / 2, y: geo.size.height * 0.55)
                            positioned = true
                        }
                    }
                    .onReceive(roamTimer) { _ in
                        guard scenePhase == .active,
                              store.config.roamingEnabled,
                              !isDragging,
                              !store.isSpeaking,
                              store.currentState != .sleep,
                              store.currentState != .happy,
                              geo.size.width > petSize + 24 else { return }

                        if store.currentState != .walk {
                            store.currentState = .walk
                        }
                        var nx = petPos.x + roamDirX * 1.45
                        var ny = petPos.y + roamDirY * 0.55
                        if nx >= geo.size.width - pad {
                            nx = geo.size.width - pad
                            roamDirX = -1
                        } else if nx <= pad {
                            nx = pad
                            roamDirX = 1
                        }
                        if ny >= geo.size.height - pad {
                            ny = geo.size.height - pad
                            roamDirY = -abs(roamDirY)
                        } else if ny <= pad {
                            ny = pad
                            roamDirY = abs(roamDirY)
                        }
                        facingRight = roamDirX > 0
                        petPos = CGPoint(x: nx, y: ny)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // 6 Action Switcher Chips
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(PetAnimState.allCases) { st in
                            Button {
                                if st != .walk { store.config.roamingEnabled = false }
                                store.currentState = st
                            } label: {
                                Text("\(st.emoji) \(st.label)")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(
                                        store.currentState == st
                                            ? theme.accent
                                            : Color.primary.opacity(theme.isDark ? 0.16 : 0.08),
                                        in: Capsule()
                                    )
                                    .foregroundColor(
                                        store.currentState == st
                                            ? .white
                                            : (theme.isDark ? .white : .primary)
                                    )
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                }

                // Quick Chat Bar
                HStack(spacing: 8) {
                    TextField("跟鱼嘟嘟说句话（说「记住...」自动入记忆本）", text: $quickInput)
                        .textFieldStyle(.plain)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule())
                        .onSubmit { submitQuickChat() }

                    Button(action: submitQuickChat) {
                        Image(systemName: "paperplane.fill")
                            .foregroundColor(.white)
                            .padding(11)
                            .background(theme.accent, in: Circle())
                    }
                    .disabled(quickInput.trimmingCharacters(in: .whitespaces).isEmpty || store.isThinking)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 12)
            }
        }
    }

    private func submitQuickChat() {
        let msg = quickInput
        quickInput = ""
        store.sendMessage(msg)
    }
}

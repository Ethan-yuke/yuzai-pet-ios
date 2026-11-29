import SwiftUI

struct MemoryAndChatView: View {
    @EnvironmentObject private var store: PetStore
    @State private var newMemory: String = ""
    @State private var chatInput: String = ""

    var body: some View {
        NavigationStack {
            List {
                Section("鱼嘟嘟的长期记忆本（本地持久化）") {
                    HStack {
                        TextField("新增一条记忆（如：我喜欢喝冰美式）", text: $newMemory)
                        Button("记住") {
                            store.addMemory(newMemory)
                            newMemory = ""
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(newMemory.trimmingCharacters(in: .whitespaces).isEmpty)
                    }

                    if store.memories.isEmpty {
                        Text("还没有记忆，添加后鱼嘟嘟在聊天时会自动记住它们。")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(store.memories) { mem in
                            HStack(spacing: 8) {
                                Image(systemName: "sparkles")
                                    .foregroundColor(store.currentTheme.accent)
                                Text(mem.content)
                                    .font(.subheadline)
                            }
                        }
                        .onDelete(perform: store.deleteMemory)
                    }
                }

                Section("最近对话记录") {
                    ForEach(Array(store.messages.suffix(12))) { msg in
                        HStack {
                            if msg.isUser { Spacer() }
                            Text(msg.text)
                                .font(.subheadline)
                                .padding(10)
                                .background(
                                    msg.isUser ? store.currentTheme.accent : Color.secondary.opacity(0.14),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                )
                                .foregroundColor(msg.isUser ? .white : .primary)
                            if !msg.isUser { Spacer() }
                        }
                        .listRowSeparator(.hidden)
                    }

                    HStack {
                        TextField("输入消息...", text: $chatInput)
                            .onSubmit { sendChat() }
                        Button("发送") { sendChat() }
                            .buttonStyle(.borderedProminent)
                            .disabled(chatInput.trimmingCharacters(in: .whitespaces).isEmpty || store.isThinking)
                    }
                }
            }
            .navigationTitle("AI 记忆与对话")
        }
    }

    private func sendChat() {
        let t = chatInput
        chatInput = ""
        store.sendMessage(t)
    }
}

struct ThemeAndSettingsView: View {
    @EnvironmentObject private var store: PetStore

    var body: some View {
        NavigationStack {
            Form {
                Section("内置主题美学中心") {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(PetTheme.all) { t in
                            Button {
                                store.config.themeId = t.id
                            } label: {
                                VStack(spacing: 6) {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(LinearGradient(colors: [t.bgTop, t.bgBottom], startPoint: .top, endPoint: .bottom))
                                        .frame(height: 52)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .stroke(store.config.themeId == t.id ? t.accent : .clear, lineWidth: 2.5)
                                        )
                                    Text(t.name)
                                        .font(.caption.bold())
                                        .foregroundColor(.primary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("桌宠基础设置") {
                    TextField("桌宠昵称", text: $store.config.petName)
                    Toggle("中文语音播报 (AVSpeech)", isOn: $store.config.voiceEnabled)
                    Toggle("启动时自动自由漫游", isOn: $store.config.roamingEnabled)
                }

                Section("自带 API Key (BYOK · 零服务器费用)") {
                    Toggle("免 Key 演示模式", isOn: $store.config.demoMode)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(AiPreset.all) { p in
                                Button(p.name) {
                                    store.config.baseUrl = p.baseUrl
                                    store.config.model = p.model
                                }
                                .buttonStyle(.bordered)
                                .tint(store.config.baseUrl == p.baseUrl ? store.currentTheme.accent : .secondary)
                            }
                        }
                    }

                    TextField("Base URL", text: $store.config.baseUrl)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Model 名称", text: $store.config.model)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("API Key（本地保存，仅发往你配置的接口）", text: $store.config.apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            .navigationTitle("主题与 AI 设置")
        }
    }
}

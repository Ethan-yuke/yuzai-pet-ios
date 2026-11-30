import SwiftUI
import UniformTypeIdentifiers

/// Fullscreen built-in AI, Persona (50,000-char file store), Speech Input (Hear),
/// Speech Output (Speak), and PiP + Shortcuts Guide subpage (1:1 Android MemoryAiSettingsSheet + PetSettingsSheet).
struct AiAndVoiceSettingsView: View {
    @EnvironmentObject private var vm: YuzaiAppViewModel
    let palette: MemoryBookPalette
    let onBack: () -> Void

    @State private var showAiKey = false
    @State private var showAsrKey = false
    @State private var showTtsKey = false
    @State private var testingConnection = false
    @State private var testFeedback: String = ""

    @State private var showPersonaImporter = false
    @State private var showPersonaExporter = false
    @State private var personaExportDoc: YuzaiExportDocument? = nil

    var body: some View {
        VStack(spacing: 0) {
            // 56pt Top Bar
            HStack(spacing: 8) {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(palette.ink)
                        .frame(width: 40, height: 40)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("AI、人设与语音设置")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(palette.ink)
                    Text("全局 BYOK 接口 · 独立大文档人设 · 听与说双引擎")
                        .font(.system(size: 11.5))
                        .foregroundColor(palette.inkMuted)
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: 56)
            .background(palette.surface)

            Rectangle().fill(palette.hairline).frame(height: 0.8)

            ScrollView {
                VStack(spacing: 16) {
                    globalAiCard
                    personaAndProfileCard
                    speechHearCard
                    speechSpeakCard
                    pipAndShortcutsGuideCard
                }
                .padding(16)
            }
            .background(palette.canvas)
        }
        .background(palette.canvas.ignoresSafeArea())
        .fileImporter(
            isPresented: $showPersonaImporter,
            allowedContentTypes: [.plainText, .json, .data],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                do {
                    let info = try PetPersonaFileStore.shared.importPersonaDocument(from: url)
                    vm.config.personaFileName = info.displayName
                    vm.personaEditorText = PetPersonaFileStore.shared.loadActivePersona(config: vm.config)
                    vm.showToast("已导入人设「\(info.displayName)」(\(info.charCount) 字)")
                } catch {
                    vm.showToast("导入失败：\(error.localizedDescription)")
                }
            case .failure(let err):
                vm.showToast("读取失败：\(err.localizedDescription)")
            }
        }
        .fileExporter(
            isPresented: $showPersonaExporter,
            document: personaExportDoc,
            contentType: .plainText,
            defaultFilename: "\(vm.config.petName)_人设模板.md"
        ) { result in
            if case .success = result {
                vm.showToast("已导出标准 .md 人设模板")
            }
        }
    }

    // MARK: - Card 1: Global AI Interface (BYOK)

    private var globalAiCard: some View {
        settingsCard(title: "1. 全局 AI 接口（BYOK · 纯本地密钥）") {
            Toggle("启用 AI 智能对话与多模态识屏", isOn: $vm.config.aiChatEnabled)
                .font(.system(size: 14))
                .tint(palette.accent)
            Toggle("启用长期记忆纸页与授权日记注入", isOn: $vm.config.aiMemoryEnabled)
                .font(.system(size: 14))
                .tint(palette.accent)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(AiPreset.all) { preset in
                        Button(preset.name) {
                            vm.config.aiBaseUrl = preset.baseUrl
                            vm.config.aiModel = preset.model
                            vm.config.aiChatEnabled = true
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(vm.config.aiBaseUrl == preset.baseUrl ? palette.accent : palette.inkSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(vm.config.aiBaseUrl == preset.baseUrl ? palette.accentSoft : palette.surfaceSubtle, in: Capsule())
                    }
                }
            }

            monoField("接口地址（Base URL / OpenAI 或 Gemini）", text: $vm.config.aiBaseUrl, placeholder: "https://ark.cn-beijing.volces.com/api/v3")
            monoField("模型名称（推荐多模态识图模型）", text: $vm.config.aiModel, placeholder: "doubao-1-5-vision-pro-32k-250115")
            secretField("API Key（仅保存在本机）", text: $vm.config.aiApiKey, isRevealed: $showAiKey)

            if !testFeedback.isEmpty {
                Text(testFeedback)
                    .font(.system(size: 12))
                    .foregroundColor(testFeedback.hasPrefix("✓") ? palette.accent : palette.danger)
            }

            HStack {
                Spacer()
                Button {
                    runConnectionTest()
                } label: {
                    HStack(spacing: 6) {
                        if testingConnection { ProgressView().scaleEffect(0.75) }
                        Text("测试连通")
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(palette.ink)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(palette.surfaceSubtle, in: Capsule())
                }
                .disabled(testingConnection)

                Button("保存配置") {
                    vm.showToast("AI 接口配置已保存到本机")
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(palette.accentOn)
                .padding(.horizontal, 16)
                .frame(height: 36)
                .background(palette.accent, in: Capsule())
            }
        }
    }

    // MARK: - Card 2: Standalone Persona (50,000 chars) & User Profile

    private var personaAndProfileCard: some View {
        let chars = vm.personaEditorText.count
        let tokens = PetPersonaFileStore.estimateTokens(vm.personaEditorText)
        return settingsCard(title: "2. 角色档案、自定义人设与主人画像") {
            HStack {
                Text("当前档案：\(vm.config.personaFileName)")
                    .font(.system(size: 12))
                    .foregroundColor(palette.inkMuted)
                Spacer()
                Text("\(chars) 字 · 约 \(tokens) Token")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundColor(palette.accent)
            }

            HStack(spacing: 10) {
                monoField("助手称呼", text: $vm.config.petName, placeholder: "鱼嘟嘟")
                monoField("怎么称呼你", text: $vm.config.userNickname, placeholder: "主人")
            }

            monoField("主人画像与回答偏好（选填）", text: $vm.config.userProfileSummary, placeholder: "如：独立开发者，喜欢先给结论、爱喝冰美式")

            // Quick Persona Style Presets
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(YuzaiPetConfig.personaPresets, id: \.name) { preset in
                        Button(preset.name) {
                            vm.personaEditorText = preset.body
                            vm.config.personaFileName = "\(preset.name).md"
                            vm.savePersonaFromEditor()
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(palette.inkSecondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(palette.surfaceSubtle, in: Capsule())
                    }
                }
            }

            TextEditor(text: $vm.personaEditorText)
                .font(.system(size: 13.5))
                .foregroundColor(palette.inkBody)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 165, maxHeight: 260)
                .padding(10)
                .background(palette.surfaceSubtle, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.border, lineWidth: 1))

            HStack(spacing: 8) {
                Button("导入文档") { showPersonaImporter = true }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(palette.ink)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(palette.surfaceSubtle, in: Capsule())

                Button("导出模板") {
                    let md = PetPersonaFileStore.defaultTemplateMarkdown(petName: vm.config.petName)
                    personaExportDoc = YuzaiExportDocument(data: Data(md.utf8))
                    showPersonaExporter = true
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(palette.ink)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(palette.surfaceSubtle, in: Capsule())

                Button("恢复默认") {
                    let info = PetPersonaFileStore.shared.resetToDefault(petName: vm.config.petName)
                    vm.config.personaFileName = info.displayName
                    vm.personaEditorText = PetPersonaFileStore.shared.loadActivePersona(config: vm.config)
                    vm.showToast("已恢复默认角色档案")
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(palette.inkSecondary)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(palette.surfaceSubtle, in: Capsule())

                Spacer()
            }

            Button {
                vm.savePersonaFromEditor()
            } label: {
                Text("保存称呼与人设（独立文件存储，上限 50,000 字）")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(palette.accent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 40)
                    .background(palette.accentSoft, in: Capsule())
                    .overlay(Capsule().stroke(palette.accentBorder, lineWidth: 1))
            }
        }
    }

    // MARK: - Card 3: Hear (Cloud ASR / Apple SFSpeechRecognizer)

    private var speechHearCard: some View {
        settingsCard(title: "3. 听 · 语音输入（苹果离线 + 云端听写）") {
            Toggle("优先使用云端听写（未配置或断网自动用苹果离线识别）", isOn: $vm.config.preferCloudAsr)
                .font(.system(size: 13.5))
                .tint(palette.accent)
            Toggle("单击桌宠直接开始语音对话", isOn: $vm.config.tapPetStartsVoice)
                .font(.system(size: 13.5))
                .tint(palette.accent)

            HStack {
                Text("云端听写接口（/v1~/vN → /audio/transcriptions）")
                    .font(.system(size: 12))
                    .foregroundColor(palette.inkMuted)
                Spacer()
                Button("填入全局 AI") {
                    vm.config.asrUseGlobalAi = false
                    vm.config.asrEndpoint = vm.config.aiBaseUrl
                    vm.config.asrApiKey = vm.config.aiApiKey
                    vm.showToast("已填入全局 AI 地址与 Key")
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(palette.accent)
            }

            monoField("听写 Base URL（留空直接走苹果离线中文听写）", text: $vm.config.asrEndpoint, placeholder: "https://api.openai.com/v1")
            monoField("听写模型", text: $vm.config.asrModel, placeholder: "whisper-1")
            secretField("听写 API Key", text: $vm.config.asrApiKey, isRevealed: $showAsrKey)
        }
    }

    // MARK: - Card 4: Speak (AVSpeechSynthesizer / Cloud TTS)

    private var speechSpeakCard: some View {
        settingsCard(title: "4. 说 · 语音播报与音色") {
            Toggle("开启语音播报", isOn: $vm.config.voiceEnabled)
                .font(.system(size: 14))
                .tint(palette.accent)
            Toggle("切回桌面/画中画时继续播完回复", isOn: $vm.config.keepVoicePlayingOnAutoHide)
                .font(.system(size: 13.5))
                .tint(palette.accent)

            Picker("音源模式", selection: $vm.config.voiceMode) {
                ForEach(PetVoiceMode.allCases) { m in
                    Text(m.label).tag(m)
                }
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("语速").font(.system(size: 12.5)).foregroundColor(palette.inkSecondary)
                    Spacer()
                    Text(String(format: "%.2fx", vm.config.voiceRate)).font(.system(size: 12, design: .monospaced)).foregroundColor(palette.inkMuted)
                }
                Slider(value: $vm.config.voiceRate, in: 0.70...1.50, step: 0.05).tint(palette.accent)

                HStack {
                    Text("音调").font(.system(size: 12.5)).foregroundColor(palette.inkSecondary)
                    Spacer()
                    Text(String(format: "%.2f", vm.config.voicePitch)).font(.system(size: 12, design: .monospaced)).foregroundColor(palette.inkMuted)
                }
                Slider(value: $vm.config.voicePitch, in: 0.70...1.60, step: 0.05).tint(palette.accent)
            }

            if vm.config.voiceMode == .cloudTts {
                HStack {
                    Text("云端 TTS（/audio/speech）").font(.system(size: 12)).foregroundColor(palette.inkMuted)
                    Spacer()
                    Button("填入全局 AI") {
                        vm.config.cloudTtsUseGlobalAi = false
                        vm.config.cloudTtsEndpoint = vm.config.aiBaseUrl
                        vm.config.cloudTtsApiKey = vm.config.aiApiKey
                        vm.showToast("已填入全局 AI 地址与 Key")
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(palette.accent)
                }
                monoField("云端 TTS 地址", text: $vm.config.cloudTtsEndpoint, placeholder: "https://api.openai.com/v1")
                HStack(spacing: 10) {
                    monoField("模型", text: $vm.config.cloudTtsModel, placeholder: "tts-1")
                    monoField("音色 ID", text: $vm.config.cloudTtsVoiceId, placeholder: "alloy")
                }
                secretField("云端 TTS Key", text: $vm.config.cloudTtsApiKey, isRevealed: $showTtsKey)
            }

            Button {
                vm.voiceEngine.speak("嗨，我是\(vm.config.petName)，很高兴陪在你身边呀！", config: vm.config, emotion: .happy)
            } label: {
                Label("试听一句", systemImage: "speaker.wave.2.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(palette.accent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background(palette.accentSoft, in: Capsule())
            }
        }
    }

    // MARK: - Card 5: PiP Floating & Scheme B Shortcuts Guide

    private var pipAndShortcutsGuideCard: some View {
        settingsCard(title: "5. 画中画悬浮与「小红书一键随屏摘录」配置") {
            Toggle("退回主屏幕时自动缩进画中画悬浮", isOn: $vm.config.autoPiPOnBackground)
                .font(.system(size: 13.5))
                .tint(palette.accent)

            VStack(alignment: .leading, spacing: 6) {
                Text("方案 B：免留废图一键看小红书画面总结（仅需 10 秒配一次）")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(palette.ink)
                Text("""
1. 打开 iPad / iPhone 自带的「快捷指令」App → 点右上角「+」新建；
2. 第 1 步添加「截屏」；
3. 第 2 步搜索并添加「鱼仔随屏摘录与总结」，把「截屏」结果连入「画面截图」；
4. 把这条快捷指令绑到辅助触控小白点 / 控制中心 / 敲背面：以后刷小红书点一下，不存废图直接总结进「随屏摘录」并语音播报！
""")
                .font(.system(size: 12))
                .foregroundColor(palette.inkSecondary)
                .lineSpacing(4)
            }
            .padding(12)
            .background(palette.surfaceSubtle, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    // MARK: - Helpers

    private func runConnectionTest() {
        testingConnection = true
        testFeedback = ""
        Task {
            do {
                let ms = try await AiCuratorService.testConnection(
                    baseUrl: vm.config.aiBaseUrl,
                    model: vm.config.aiModel,
                    apiKey: vm.config.aiApiKey
                )
                testFeedback = "✓ 连通成功，响应耗时 \(ms) ms"
            } catch {
                testFeedback = "✗ 连通失败：\(error.localizedDescription)"
            }
            testingConnection = false
        }
    }

    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(palette.ink)
            content()
        }
        .padding(16)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(palette.border, lineWidth: 1))
    }

    private func monoField(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 12)).foregroundColor(palette.inkSecondary)
            TextField(placeholder, text: text)
                .font(.system(size: 13.5, design: .monospaced))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundColor(palette.ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(palette.surfaceSubtle, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.border, lineWidth: 0.8))
        }
    }

    private func secretField(_ label: String, text: Binding<String>, isRevealed: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 12)).foregroundColor(palette.inkSecondary)
            HStack {
                if isRevealed.wrappedValue {
                    TextField("sk-...", text: text)
                        .font(.system(size: 13.5, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    SecureField("sk-...", text: text)
                        .font(.system(size: 13.5, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Button { isRevealed.wrappedValue.toggle() } label: {
                    Image(systemName: isRevealed.wrappedValue ? "eye.slash" : "eye")
                        .font(.system(size: 14))
                        .foregroundColor(palette.inkMuted)
                }
            }
            .foregroundColor(palette.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(palette.surfaceSubtle, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.border, lineWidth: 0.8))
        }
    }
}

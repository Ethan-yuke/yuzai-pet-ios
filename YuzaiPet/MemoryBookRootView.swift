import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct MemoryBookRootView: View {
    @EnvironmentObject private var vm: YuzaiAppViewModel
    @Environment(\.colorScheme) private var systemScheme

    @State private var composerText: String = ""
    @FocusState private var composerFocused: Bool
    @State private var selectedPhotoItem: PhotosPickerItem? = nil

    // Dialogs & sheets
    @State private var showNewFolderAlert = false
    @State private var newFolderName = ""
    @State private var showMoveFolderSheet = false
    @State private var showNewDiarySheet = false
    @State private var newDiaryTitle = ""
    @State private var newDiaryContent = ""
    @State private var showClearConfirm = false

    // Backup export / import
    @State private var exportDoc: YuzaiExportDocument? = nil
    @State private var exportContentType: UTType = .json
    @State private var exportDefaultName: String = "yuzai_memory_backup.json"
    @State private var showExporter = false
    @State private var showImporter = false

    private var p: MemoryBookPalette {
        MemoryBookPalette.resolve(override: vm.book.darkThemeOverride, systemScheme: systemScheme)
    }

    private var inMultiSelect: Bool {
        vm.section == .diary && !vm.selectedDiaryIds.isEmpty
    }

    var body: some View {
        ZStack(alignment: .leading) {
            p.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                if vm.showSearchBar && !inMultiSelect {
                    searchBarStrip
                }
                if vm.clipboardHintImage != nil || vm.clipboardHintText != nil {
                    clipboardCaptureBanner
                }
                if vm.voiceEngine.isListening {
                    liveVoiceBanner
                }

                // Active workspace content
                Group {
                    switch vm.section {
                    case .petStage:
                        PetStageView(palette: p)
                    case .chat:
                        chatStreamView
                    case .diary:
                        diaryListView
                    case .memory:
                        memoryLibraryView
                    case .calendar:
                        calendarAndBackupView
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Bottom area: Multi-select 5 capsules OR Composer (for Chat / Diary / Memory)
                if inMultiSelect {
                    multiSelectCapsuleBar
                } else if vm.section == .chat || vm.section == .diary || vm.section == .memory {
                    bottomComposerArea
                }
            }
            // Wide-area right-swipe gesture to open drawer (1:1 Android MemoryBookOverlay)
            .simultaneousGesture(
                DragGesture(minimumDistance: 24)
                    .onEnded { v in
                        let dx = v.translation.width
                        let dy = abs(v.translation.height)
                        if !vm.drawerOpen && !vm.showAiSettings && dx > 48 && dx > dy * 1.35 {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                                vm.drawerOpen = true
                            }
                        }
                    }
            )

            // Scrim & 276pt Left Drawer
            if vm.drawerOpen {
                p.scrim
                    .ignoresSafeArea()
                    .onTapGesture {
                        withAnimation(.easeOut(duration: 0.2)) { vm.drawerOpen = false }
                    }
                    .transition(.opacity)

                drawerPanel
                    .frame(width: 276)
                    .transition(.move(edge: .leading))
            }

            // Fullscreen Built-In AI & Voice Settings Subpage
            if vm.showAiSettings {
                AiAndVoiceSettingsView(palette: p) {
                    withAnimation(.easeOut(duration: 0.22)) { vm.showAiSettings = false }
                }
                .transition(.move(edge: .trailing))
                .zIndex(20)
            }

            // Top Floating Pill Toast (66pt from top)
            if let toast = vm.toastMessage {
                VStack {
                    HStack(spacing: 8) {
                        Circle().fill(p.accent).frame(width: 6, height: 6)
                        Text(toast)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(p.toastInk)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(p.toastBg, in: Capsule())
                    .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
                    .padding(.top, 66)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .move(edge: .top)))
                .zIndex(30)
            }
        }
        .preferredColorScheme(vm.book.darkThemeOverride.map { $0 ? .dark : .light })
        .onChange(of: vm.focusComposerTrigger) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                composerFocused = true
            }
        }
        .onChange(of: selectedPhotoItem) { newItem in
            guard let item = newItem else { return }
            selectedPhotoItem = nil
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let img = UIImage(data: data) {
                    if vm.section == .diary && vm.selectedFolderFilter == MemoryBookStore.folderCaptures {
                        vm.summarizeCapturedImage(img, sourceApp: "相册截图")
                    } else {
                        vm.attachPhoto(img)
                    }
                }
            }
        }
        .sheet(item: Binding(
            get: { vm.activeDiaryDetailId.flatMap { id in vm.book.diaries.first(where: { $0.id == id }) } },
            set: { if $0 == nil { vm.activeDiaryDetailId = nil } }
        )) { entry in
            DiaryDetailSheet(entry: entry, palette: p)
                .environmentObject(vm)
        }
        .sheet(isPresented: $showNewDiarySheet) {
            newDiaryModal
        }
        .sheet(isPresented: $showMoveFolderSheet) {
            moveFolderModal
        }
        .alert("新建文件夹", isPresented: $showNewFolderAlert) {
            TextField("输入文件夹名称", text: $newFolderName)
            Button("取消", role: .cancel) { newFolderName = "" }
            Button("创建") {
                vm.addFolder(name: newFolderName)
                newFolderName = ""
            }
        }
        .alert("清空对话记录？", isPresented: $showClearConfirm) {
            Button("取消", role: .cancel) {}
            Button("清空对话", role: .destructive) { vm.clearChatMessages() }
        } message: {
            Text("仅清空对话流，长期记忆纸页、行动简报和日记都会完整保留。")
        }
        .fileExporter(
            isPresented: $showExporter,
            document: exportDoc,
            contentType: exportContentType,
            defaultFilename: exportDefaultName
        ) { result in
            switch result {
            case .success: vm.showToast("备份文件已导出")
            case .failure(let err): vm.showToast("导出失败：\(err.localizedDescription)")
            }
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.json, .zip, .data],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                do {
                    let bytes = try Data(contentsOf: url)
                    let restored = try MemoryBookStore.shared.importBackupData(bytes)
                    vm.book = restored
                    vm.storageStats = MemoryBookStore.shared.computeStorageStats()
                    vm.showToast("已成功恢复记忆本（兼容安卓/iOS）")
                } catch {
                    vm.showToast("恢复失败：\(error.localizedDescription)")
                }
            case .failure(let err):
                vm.showToast("读取失败：\(err.localizedDescription)")
            }
        }
    }

    // MARK: - 56pt Frameless Top Bar

    private var topBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if inMultiSelect {
                    Text("已选 \(vm.selectedDiaryIds.count) 篇")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(p.ink)
                    Spacer()
                    Button("全选") {
                        let ids = filteredDiaries.map(\.id)
                        vm.selectedDiaryIds = Set(ids)
                    }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(p.inkSecondary)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(p.surfaceSubtle, in: Capsule())

                    Button("完成") {
                        vm.selectedDiaryIds.removeAll()
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(p.accent)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(p.accentSoft, in: Capsule())
                } else {
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                            vm.drawerOpen = true
                        }
                    } label: {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundColor(p.ink)
                            .frame(width: 44, height: 44)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text(topBarTitle)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(p.ink)
                            .lineLimit(1)
                        Text(topBarSubtitle)
                            .font(.system(size: 11.5))
                            .foregroundColor(p.inkMuted)
                            .lineLimit(1)
                    }

                    Spacer()

                    // Quick PiP toggle button right in top bar
                    if vm.pipController.isPiPSupported {
                        Button {
                            vm.pipController.togglePiP()
                            vm.showToast(vm.pipController.isPiPActive ? "已关闭画中画悬浮" : "已开启画中画悬浮陪伴")
                        } label: {
                            Image(systemName: vm.pipController.isPiPActive ? "pip.exit" : "pip.enter")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundColor(vm.pipController.isPiPActive ? p.accent : p.inkSecondary)
                                .frame(width: 38, height: 38)
                                .background(vm.pipController.isPiPActive ? p.accentSoft : .clear, in: Circle())
                        }
                    }

                    // Search toggle
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            vm.showSearchBar.toggle()
                            if !vm.showSearchBar { vm.searchQuery = "" }
                        }
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundColor(vm.showSearchBar ? p.accent : p.inkSecondary)
                            .frame(width: 38, height: 38)
                            .background(vm.showSearchBar ? p.accentSoft : .clear, in: Circle())
                    }

                    // Switch between Pet Stage and MemoryBook Chat
                    Button {
                        vm.section = (vm.section == .petStage) ? .chat : .petStage
                    } label: {
                        Image(systemName: vm.section == .petStage ? "bubble.left.and.bubble.right" : "fish.fill")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundColor(vm.section == .petStage ? p.accent : p.inkSecondary)
                            .frame(width: 38, height: 38)
                            .background(vm.section == .petStage ? p.accentSoft : .clear, in: Circle())
                    }
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 56)
            .background(p.surface)

            Rectangle().fill(p.hairline).frame(height: 0.8)
        }
    }

    private var topBarTitle: String {
        switch vm.section {
        case .petStage: return "\(vm.config.petName) · 陪伴屋"
        case .chat: return "\(vm.config.petName)对话"
        case .diary: return "随笔与归档"
        case .memory: return "AI 记忆库"
        case .calendar: return "日历与本地备份"
        }
    }

    private var topBarSubtitle: String {
        switch vm.section {
        case .petStage: return vm.pipController.isPiPActive ? "画中画悬浮陪伴中" : "6 套活体 Lottie · 点顶部图标开画中画"
        case .chat: return vm.config.aiMemoryEnabled ? "本地记忆已开启" : "对话模式"
        case .diary: return "共 \(filteredDiaries.count) 篇 · 长按多选"
        case .memory: return "\(vm.book.totalMemoryEntryCount()) 条长期记忆"
        case .calendar: return "纯本机透明存储 · 安卓/iOS 互通"
        }
    }

    private var searchBarStrip: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundColor(p.inkMuted).font(.system(size: 14))
            TextField("搜索对话、随屏摘录或日记...", text: $vm.searchQuery)
                .font(.system(size: 14))
                .foregroundColor(p.ink)
            if !vm.searchQuery.isEmpty {
                Button { vm.searchQuery = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundColor(p.inkMuted)
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
        .background(p.surfaceSubtle, in: Capsule())
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(p.surface)
    }

    // MARK: - Scheme C: Clipboard Image / Xiaohongshu Link Quick Summarize Banner

    private var clipboardCaptureBanner: some View {
        HStack(spacing: 10) {
            if let img = vm.clipboardHintImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 36, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                Image(systemName: "doc.on.clipboard")
                    .foregroundColor(p.accent)
                    .frame(width: 32, height: 32)
                    .background(p.accentSoft, in: Circle())
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(vm.clipboardHintImage != nil ? "检测到剪贴板有截图" : "检测到剪贴板有笔记/链接")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(p.ink)
                Text("让\(vm.config.petName)一键总结并存入「随屏摘录」")
                    .font(.system(size: 11.5))
                    .foregroundColor(p.inkSecondary)
            }
            Spacer()
            Button("一键总结") {
                if let img = vm.clipboardHintImage {
                    vm.summarizeCapturedImage(img, sourceApp: "剪贴板截图")
                } else if let text = vm.clipboardHintText {
                    vm.dismissClipboardHint()
                    vm.section = .chat
                    vm.sendChatMessage("请帮我总结下面这段刚复制的内容，提取核心要点并存成一篇随屏摘录日记：\n\(text)", sourceTag: "剪贴板摘录")
                }
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(p.accentOn)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(p.accent, in: Capsule())

            Button { vm.dismissClipboardHint() } label: {
                Image(systemName: "xmark").font(.system(size: 12)).foregroundColor(p.inkMuted)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(p.accentSoft)
        .overlay(Rectangle().fill(p.accentBorder).frame(height: 0.8), alignment: .bottom)
    }

    private var liveVoiceBanner: some View {
        HStack(spacing: 10) {
            Circle().fill(p.danger).frame(width: 8, height: 8)
            Text(vm.voiceEngine.liveTranscript.isEmpty ? "正在倾听，说完点右侧停止..." : vm.voiceEngine.liveTranscript)
                .font(.system(size: 13))
                .foregroundColor(p.ink)
                .lineLimit(2)
            Spacer()
            Button("说完发送") {
                vm.voiceEngine.stopListening(config: vm.config)
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(p.danger, in: Capsule())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(p.dangerSoft)
    }

    // MARK: - Chat Stream View (Frameless AI Replies + User Bubbles)

    private var filteredMessages: [MemoryChatMessage] {
        let q = vm.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return vm.book.messages }
        return vm.book.messages.filter { $0.text.localizedCaseInsensitiveContains(q) }
    }

    private var chatStreamView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    Text(todayHeaderString)
                        .font(.system(size: 12))
                        .foregroundColor(p.inkMuted)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 14)
                        .padding(.bottom, 4)

                    ForEach(filteredMessages) { msg in
                        if msg.role == "user" {
                            userBubbleRow(msg).id(msg.id)
                        } else {
                            aiFramelessRow(msg).id(msg.id)
                        }
                    }

                    if vm.isThinking {
                        HStack(spacing: 8) {
                            ProgressView().tint(p.accent)
                            Text("\(vm.config.petName)正在思考...")
                                .font(.system(size: 13))
                                .foregroundColor(p.inkMuted)
                        }
                        .padding(.top, 4)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 18)
            }
            .onChange(of: vm.book.messages.count) { _ in
                if let last = filteredMessages.last {
                    withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
    }

    private var todayHeaderString: String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "今天 · MM月dd日 EEEE"
        return df.string(from: Date())
    }

    private func userBubbleRow(_ msg: MemoryChatMessage) -> some View {
        HStack {
            Spacer(minLength: 48)
            VStack(alignment: .trailing, spacing: 4) {
                VStack(alignment: .leading, spacing: 8) {
                    if let imgId = msg.imageId, let uiImg = MemoryBookStore.shared.loadImage(imageId: imgId) {
                        Image(uiImage: uiImg)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: 220, maxHeight: 144)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    if !msg.text.isEmpty {
                        Text(msg.text)
                            .font(.system(size: 15))
                            .lineSpacing(4)
                            .foregroundColor(p.ink)
                    }
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 11)
                .background(
                    p.bubbleUser,
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )
                .frame(maxWidth: 310, alignment: .trailing)

                HStack(spacing: 6) {
                    if let tag = msg.sourceTag {
                        Text(tag).font(.system(size: 10.5)).foregroundColor(p.inkMuted)
                    }
                    Text(MemoryBookStore.formatShortTime(msg.createdAtMs))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(p.inkMuted)
                }
            }
        }
        .padding(.top, 6)
    }

    private func aiFramelessRow(_ msg: MemoryChatMessage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(msg.text)
                .font(.system(size: 15))
                .lineSpacing(6)
                .foregroundColor(p.inkBody)
                .textSelection(.enabled)

            if let badge = msg.badgeText {
                Button {
                    if msg.badgeTargetView == "DIARY_DETAIL", let did = msg.badgeDiaryId {
                        vm.activeDiaryDetailId = did
                    } else if msg.badgeTargetView == "MEMORY" {
                        vm.section = .memory
                    } else if msg.badgeTargetView == "DIARY" {
                        vm.section = .diary
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles").font(.system(size: 11))
                        Text(badge).font(.system(size: 12, weight: .medium))
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundColor(p.accent)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(p.accentSoft, in: Capsule())
                    .overlay(Capsule().stroke(p.accentBorder, lineWidth: 0.8))
                }
            }
        }
        .padding(.bottom, 6)
    }

    // MARK: - Diary & Captures View (with Long-Press Multi-Select)

    private var filteredDiaries: [MemoryDiaryEntry] {
        let q = vm.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = vm.book.diaries.filter { d in
            let matchesFolder: Bool
            switch vm.selectedFolderFilter {
            case "ALL": matchesFolder = true
            case "AI_READABLE": matchesFolder = d.aiReadable
            default: matchesFolder = d.folderId == vm.selectedFolderFilter
            }
            let matchesQuery = q.isEmpty || d.title.localizedCaseInsensitiveContains(q) || d.content.localizedCaseInsensitiveContains(q)
            return matchesFolder && matchesQuery
        }
        return list.sorted {
            if $0.pinned != $1.pinned { return $0.pinned }
            return $0.updatedAtMs > $1.updatedAtMs
        }
    }

    private var diaryListView: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                // Quick action banner for Captures folder (Scheme B + C)
                if vm.selectedFolderFilter == MemoryBookStore.folderCaptures {
                    HStack(spacing: 10) {
                        Image(systemName: "camera.viewfinder")
                            .font(.system(size: 20))
                            .foregroundColor(p.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("随屏摘录 · 方案 B + C")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundColor(p.ink)
                            Text("支持从快捷指令静默截屏传入，或点右侧直接选最新截图让 AI 总结归档")
                                .font(.system(size: 11.5))
                                .foregroundColor(p.inkSecondary)
                        }
                        Spacer()
                        PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                            Text("选截图总结")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(p.accentOn)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(p.accent, in: Capsule())
                        }
                    }
                    .padding(14)
                    .background(p.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(p.border, lineWidth: 1))
                }

                if filteredDiaries.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "doc.text").font(.system(size: 32)).foregroundColor(p.inkMuted)
                        Text("当前分类还没有记录")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(p.inkSecondary)
                        Text("可以在下方直接写一笔，或在聊天里发图让\(vm.config.petName)总结归档")
                            .font(.system(size: 12))
                            .foregroundColor(p.inkMuted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 56)
                } else {
                    ForEach(filteredDiaries) { entry in
                        let selected = vm.selectedDiaryIds.contains(entry.id)
                        diaryCard(entry, selected: selected)
                            .onTapGesture {
                                if inMultiSelect {
                                    vm.toggleSelectDiary(entry.id)
                                } else {
                                    vm.activeDiaryDetailId = entry.id
                                }
                            }
                            .onLongPressGesture {
                                vm.toggleSelectDiary(entry.id)
                            }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
    }

    private func diaryCard(_ entry: MemoryDiaryEntry, selected: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            if inMultiSelect {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundColor(selected ? p.accent : p.inkMuted)
                    .padding(.top, 2)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if entry.pinned {
                        Image(systemName: "pin.fill").font(.system(size: 11)).foregroundColor(p.accent)
                    }
                    Text(entry.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(p.ink)
                        .lineLimit(1)
                    Spacer()
                    if entry.aiReadable {
                        Text("AI可读")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(p.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(p.accentSoft, in: Capsule())
                    }
                }
                Text(entry.content)
                    .font(.system(size: 13.5))
                    .foregroundColor(p.inkSecondary)
                    .lineLimit(3)
                    .lineSpacing(3)

                HStack(spacing: 8) {
                    Text(folderName(for: entry.folderId))
                        .font(.system(size: 11))
                        .foregroundColor(p.inkMuted)
                    if let app = entry.sourceApp {
                        Text("· \(app)").font(.system(size: 11)).foregroundColor(p.inkMuted)
                    }
                    Spacer()
                    Text(MemoryBookStore.formatDateLabel(entry.updatedAtMs))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(p.inkMuted)
                }
            }
            if let imgId = entry.imageId, let uiImg = MemoryBookStore.shared.loadImage(imageId: imgId) {
                Image(uiImage: uiImg)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(14)
        .background(selected ? p.accentSoft : p.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(selected ? p.accent : p.border, lineWidth: selected ? 1.4 : 1)
        )
    }

    private func folderName(for id: String) -> String {
        vm.book.folders.first(where: { $0.id == id })?.name ?? "随笔"
    }

    // MARK: - Long-Press Multi-Select 5 Capsules (1:1 Android MemoryMultiSelectBar)

    private var multiSelectCapsuleBar: some View {
        HStack(spacing: 4) {
            capsuleBtn("移动", bg: .clear, fg: p.ink) { showMoveFolderSheet = true }
            capsuleBtn("置顶", bg: .clear, fg: p.ink) { vm.batchTogglePinSelectedDiaries() }
            capsuleBtn("AI可读", bg: .clear, fg: p.ink) { vm.batchToggleAiReadableSelectedDiaries() }
            capsuleBtn("AI总结", bg: p.accentSoft, fg: p.accent, bold: true) { vm.batchSummarizeSelectedDiaries() }
            capsuleBtn("删除", bg: p.dangerSoft, fg: p.danger, bold: true) { vm.batchDeleteSelectedDiaries() }
        }
        .padding(6)
        .background(p.surface, in: Capsule())
        .overlay(Capsule().stroke(p.border, lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func capsuleBtn(_ title: String, bg: Color, fg: Color, bold: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: bold ? .semibold : .medium))
                .foregroundColor(fg)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(bg, in: Capsule())
        }
    }

    // MARK: - Memory Library View (Briefings + 3 Numbered Memory Sheets)

    private var memoryLibraryView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if vm.memorySubTab == .briefing {
                    // Scope Filter Row
                    HStack(spacing: 8) {
                        ForEach(BriefingScope.allCases) { sc in
                            Button(sc.label) {
                                vm.briefingScope = sc
                            }
                            .font(.system(size: 12.5, weight: vm.briefingScope == sc ? .semibold : .medium))
                            .foregroundColor(vm.briefingScope == sc ? p.accent : p.inkSecondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(vm.briefingScope == sc ? p.accentSoft : p.surfaceSubtle, in: Capsule())
                        }
                        Spacer()
                    }

                    let items = vm.book.briefings.filter { MemoryBookStore.classifyBriefingScope(dateKey: $0.dateKey) == vm.briefingScope }
                    if items.isEmpty {
                        Text("「\(vm.briefingScope.label)」暂无行动简报。可以在下方直接写一条，或聊天时说“明天提醒我...”自动提炼。")
                            .font(.system(size: 13))
                            .foregroundColor(p.inkMuted)
                            .padding(.vertical, 28)
                    } else {
                        ForEach(items) { item in
                            HStack(spacing: 10) {
                                Button {
                                    if let idx = vm.book.briefings.firstIndex(where: { $0.id == item.id }) {
                                        vm.book.briefings[idx].done.toggle()
                                    }
                                } label: {
                                    Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 20))
                                        .foregroundColor(item.done ? p.accent : p.inkMuted)
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.text)
                                        .font(.system(size: 14.5))
                                        .strikethrough(item.done)
                                        .foregroundColor(item.done ? p.inkMuted : p.ink)
                                    HStack(spacing: 6) {
                                        Text(item.dateKey).font(.system(size: 11, design: .monospaced)).foregroundColor(p.inkMuted)
                                        if let src = item.sourceApp {
                                            Text("· \(src)").font(.system(size: 11)).foregroundColor(p.inkMuted)
                                        }
                                        if let did = item.sourceDiaryId {
                                            Button("查看原图摘录") { vm.activeDiaryDetailId = did }
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundColor(p.accent)
                                        }
                                    }
                                }
                                Spacer()
                                Button {
                                    vm.book.briefings.removeAll { $0.id == item.id }
                                } label: {
                                    Image(systemName: "trash").font(.system(size: 13)).foregroundColor(p.inkMuted)
                                }
                            }
                            .padding(12)
                            .background(p.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(p.border, lineWidth: 1))
                        }
                    }
                } else {
                    let cat: MemoryCategory = {
                        switch vm.memorySubTab {
                        case .preference: return .preference
                        case .habit: return .habit
                        default: return .promise
                        }
                    }()
                    memorySheetEditor(for: cat)
                }
            }
            .padding(16)
        }
    }

    private func memorySheetEditor(for category: MemoryCategory) -> some View {
        let binding = Binding<String>(
            get: { vm.book.sheet(for: category) },
            set: { vm.book = vm.book.withSheet(category, content: $0) }
        )
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(category.sheetTitle)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(p.ink)
                    Text("按 1. 2. 3. 编号自由编辑，像备忘录一样直观 · 每次对话自动注入 AI 大脑")
                        .font(.system(size: 11.5))
                        .foregroundColor(p.inkMuted)
                }
                Spacer()
                Button {
                    Task { await vm.refineSheetWithAi(category) }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles").font(.system(size: 12))
                        Text("AI 精炼去重").font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundColor(p.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(p.accentSoft, in: Capsule())
                    .overlay(Capsule().stroke(p.accentBorder, lineWidth: 0.8))
                }
            }

            TextEditor(text: binding)
                .font(.system(size: 14.5))
                .foregroundColor(p.inkBody)
                .scrollContentBackground(.hidden)
                .frame(minHeight: 280)
                .padding(14)
                .background(p.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(p.border, lineWidth: 1))
        }
    }

    // MARK: - Calendar & Local Backup View (Android ↔ iOS JSON/ZIP Interop)

    private var calendarAndBackupView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Storage Stats Card
                VStack(alignment: .leading, spacing: 12) {
                    Text("纯本机私有存储明细")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(p.ink)
                    HStack(spacing: 10) {
                        statTile("文字 JSON", MemoryBookStore.formatStorageBytes(vm.storageStats.textBytes))
                        statTile("共享图片库", MemoryBookStore.formatStorageBytes(vm.storageStats.imageBytes))
                        statTile("图片引用数", "\(vm.storageStats.imageCount) 张")
                    }
                    HStack(spacing: 10) {
                        statTile("日记与摘录", "\(vm.book.diaries.count) 篇")
                        statTile("长期记忆", "\(vm.book.totalMemoryEntryCount()) 条")
                        statTile("行动简报", "\(vm.book.briefings.count) 项")
                    }
                }
                .padding(16)
                .background(p.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(p.border, lineWidth: 1))

                // Cross-Platform Backup Card
                VStack(alignment: .leading, spacing: 12) {
                    Text("双端备份与恢复（Android ↔ iOS 1:1 互通）")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(p.ink)
                    Text("完全遵循鱼仔记忆本 v2 协议：安卓端导出的 .json 或含图 .zip 备份包可直接在此恢复，反之亦然。")
                        .font(.system(size: 12.5))
                        .foregroundColor(p.inkSecondary)

                    HStack(spacing: 10) {
                        Button {
                            if let data = MemoryBookStore.shared.exportJsonBackupData(vm.book) {
                                exportDoc = YuzaiExportDocument(data: data)
                                exportContentType = .json
                                exportDefaultName = "yuzai_memory_\(MemoryBookStore.todayDateKey()).json"
                                showExporter = true
                            }
                        } label: {
                            Label("导出轻量 JSON", systemImage: "square.and.arrow.up")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(p.ink)
                                .frame(maxWidth: .infinity)
                                .frame(height: 40)
                                .background(p.surfaceSubtle, in: RoundedRectangle(cornerRadius: 12))
                        }

                        Button {
                            if let res = MemoryBookStore.shared.exportFullZipBackupData(vm.book) {
                                exportDoc = YuzaiExportDocument(data: res.data)
                                exportContentType = .zip
                                exportDefaultName = "yuzai_memory_full_\(MemoryBookStore.todayDateKey()).zip"
                                showExporter = true
                            }
                        } label: {
                            Label("导出含图 ZIP", systemImage: "archivebox")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(p.accentOn)
                                .frame(maxWidth: .infinity)
                                .frame(height: 40)
                                .background(p.accent, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }

                    Button {
                        showImporter = true
                    } label: {
                        Label("智能导入恢复（支持安卓/iOS .json 或 .zip）", systemImage: "square.and.arrow.down")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(p.accent)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(p.accentSoft, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(p.accentBorder, lineWidth: 1))
                    }
                }
                .padding(16)
                .background(p.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(p.border, lineWidth: 1))
            }
            .padding(16)
        }
    }

    private func statTile(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 11)).foregroundColor(p.inkMuted)
            Text(value).font(.system(size: 15, weight: .semibold, design: .monospaced)).foregroundColor(p.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(p.surfaceSubtle, in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - Bottom Composer & Category Tabs Above Input (1:1 Android MemoryBottomComposer)

    private var bottomComposerArea: some View {
        VStack(spacing: 0) {
            Rectangle().fill(p.hairline).frame(height: 0.8)

            // Category Filter Tabs directly above input (Diary / Memory)
            if vm.section == .diary {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterPill("全部 (\(vm.book.diaries.count))", active: vm.selectedFolderFilter == "ALL") {
                            vm.selectedFolderFilter = "ALL"
                        }
                        let capCount = vm.book.diaries.filter { $0.folderId == MemoryBookStore.folderCaptures }.count
                        filterPill("随屏摘录 (\(capCount))", active: vm.selectedFolderFilter == MemoryBookStore.folderCaptures) {
                            vm.selectedFolderFilter = MemoryBookStore.folderCaptures
                        }
                        let aiCount = vm.book.diaries.filter { $0.aiReadable }.count
                        filterPill("AI 可读 (\(aiCount))", active: vm.selectedFolderFilter == "AI_READABLE") {
                            vm.selectedFolderFilter = "AI_READABLE"
                        }
                        ForEach(vm.book.folders.filter { $0.id != MemoryBookStore.folderCaptures }) { f in
                            let c = vm.book.diaries.filter { $0.folderId == f.id }.count
                            filterPill("\(f.name) (\(c))", active: vm.selectedFolderFilter == f.id) {
                                vm.selectedFolderFilter = f.id
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 6)
                }
            } else if vm.section == .memory {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        let pending = vm.book.briefings.filter { !$0.done }.count
                        filterPill("行动简报 (\(pending))", active: vm.memorySubTab == .briefing) { vm.memorySubTab = .briefing }
                        filterPill("偏好 (\(MemoryBookStore.countSheetEntries(vm.book.prefSheet)))", active: vm.memorySubTab == .preference) { vm.memorySubTab = .preference }
                        filterPill("习惯与常用 (\(MemoryBookStore.countSheetEntries(vm.book.habitSheet)))", active: vm.memorySubTab == .habit) { vm.memorySubTab = .habit }
                        filterPill("约定 (\(MemoryBookStore.countSheetEntries(vm.book.promiseSheet)))", active: vm.memorySubTab == .promise) { vm.memorySubTab = .promise }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                    .padding(.bottom, 6)
                }
            } else if vm.section == .chat && !composerFocused && composerText.isEmpty && vm.pendingImageId == nil {
                // 3 equal-width Quick Prompt Pills
                HStack(spacing: 8) {
                    quickPill("记日记") { composerText = "帮我记篇日记：" ; composerFocused = true }
                    quickPill("记偏好") { composerText = "记住我喜欢" ; composerFocused = true }
                    quickPill("今日简报") { vm.sendChatMessage("帮我看看今天的行动简报和待办") }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 4)
            }

            // Pending Image Strip in Chat
            if vm.section == .chat, let imgId = vm.pendingImageId, let uiImg = MemoryBookStore.shared.loadImage(imageId: imgId) {
                HStack(spacing: 10) {
                    Image(uiImage: uiImg)
                        .resizable().scaledToFill()
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("已附加图片（单文件共享引用）").font(.system(size: 12.5, weight: .medium)).foregroundColor(p.ink)
                        Text("压缩存储 · \(vm.pendingImageSizeKb) KB").font(.system(size: 11, design: .monospaced)).foregroundColor(p.inkMuted)
                    }
                    Spacer()
                    Button { vm.removePendingImage() } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(p.inkMuted).font(.system(size: 18))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }

            // Main 50pt Rounded Composer Pill
            HStack(alignment: .bottom, spacing: 8) {
                if vm.section == .chat {
                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        Image(systemName: "photo.badge.plus")
                            .font(.system(size: 18))
                            .foregroundColor(p.inkSecondary)
                            .frame(width: 36, height: 36)
                    }
                }

                TextField(composerPlaceholder, text: $composerText, axis: .vertical)
                    .font(.system(size: 14.5))
                    .foregroundColor(p.ink)
                    .lineLimit(1...4)
                    .focused($composerFocused)
                    .padding(.vertical, 8)
                    .onSubmit { handleComposerSubmit() }

                // Voice Mic Button (Foreground Apple SFSpeechRecognizer / Cloud ASR)
                if vm.section == .chat {
                    Button {
                        vm.startOrStopVoiceInput()
                    } label: {
                        Image(systemName: vm.voiceEngine.isListening ? "stop.fill" : "mic.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(vm.voiceEngine.isListening ? .white : p.inkSecondary)
                            .frame(width: 36, height: 36)
                            .background(vm.voiceEngine.isListening ? p.danger : p.surfaceSubtle, in: Circle())
                    }
                }

                // Send Button
                let canSend = !composerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (vm.section == .chat && vm.pendingImageId != nil)
                Button(action: handleComposerSubmit) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(canSend ? p.accentOn : p.sendIdleIcon)
                        .frame(width: 36, height: 36)
                        .background(canSend ? p.accent : p.sendIdleBg, in: Circle())
                }
                .disabled(!canSend || vm.isThinking)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(minHeight: 50)
            .background(p.surface, in: RoundedRectangle(cornerRadius: 25, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 25, style: .continuous).stroke(p.border, lineWidth: 1))
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 10)
        }
        .background(p.canvas)
    }

    private var composerPlaceholder: String {
        switch vm.section {
        case .chat: return "跟\(vm.config.petName)说句话，或发图总结..."
        case .diary: return "快速记一篇私密日记（默认仅自己可见）..."
        case .memory:
            return vm.memorySubTab == .briefing ? "新增一条今日行动简报 / 待办..." : "追加一条到「\(vm.memorySubTab.label)」编号纸页..."
        default: return "输入..."
        }
    }

    private func handleComposerSubmit() {
        let txt = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        switch vm.section {
        case .chat:
            guard !txt.isEmpty || vm.pendingImageId != nil else { return }
            composerText = ""
            vm.sendChatMessage(txt)
        case .diary:
            guard !txt.isEmpty else { return }
            composerText = ""
            vm.addDiaryQuick(title: "", content: txt, folderId: vm.selectedFolderFilter)
        case .memory:
            guard !txt.isEmpty else { return }
            composerText = ""
            if vm.memorySubTab == .briefing {
                vm.book.briefings.append(MemoryBriefingItem(text: txt))
                vm.showToast("已写入今日行动简报")
            } else {
                let cat: MemoryCategory = vm.memorySubTab == .preference ? .preference : (vm.memorySubTab == .habit ? .habit : .promise)
                vm.book = vm.book.withSheet(cat, content: MemoryBookStore.appendToMemorySheet(vm.book.sheet(for: cat), entry: txt))
                vm.showToast("已追加到「\(cat.sheetTitle)」")
            }
        default:
            break
        }
    }

    private func filterPill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                .foregroundColor(active ? p.accent : p.inkSecondary)
                .padding(.horizontal, 13)
                .frame(height: 34)
                .background(active ? p.accentSoft : p.surfaceSubtle, in: Capsule())
                .overlay(Capsule().stroke(active ? p.accentBorder : .clear, lineWidth: 0.9))
        }
    }

    private func quickPill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(p.inkSecondary)
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .background(p.surface, in: Capsule())
                .overlay(Capsule().stroke(p.border, lineWidth: 1))
        }
    }

    // MARK: - 276pt Left Drawer (1:1 Android MemoryDrawerPanel)

    private var drawerPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top header + Light/Dark toggle
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("鱼仔 · 记忆本")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundColor(p.ink)
                        Circle().fill(p.accent).frame(width: 6, height: 6)
                    }
                    Text("纯本地存储 · 越聊越懂你")
                        .font(.system(size: 11.5))
                        .foregroundColor(p.inkMuted)
                }
                Spacer()
                Button {
                    vm.book.darkThemeOverride = !p.isDark
                } label: {
                    Image(systemName: p.isDark ? "sun.max.fill" : "moon.fill")
                        .font(.system(size: 15))
                        .foregroundColor(p.inkSecondary)
                        .frame(width: 36, height: 36)
                        .background(p.surfaceSubtle, in: Circle())
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 14)

            Rectangle().fill(p.hairline).frame(height: 0.8)

            // Middle scrollable nav
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("随笔与归档")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(p.inkMuted)
                        Spacer()
                        Button("+ 新建") {
                            showNewFolderAlert = true
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(p.accent)
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    .padding(.bottom, 4)

                    drawerNavRow(icon: "doc.text", title: "全部日记", count: "\(vm.book.diaries.count)", active: vm.section == .diary && vm.selectedFolderFilter == "ALL") {
                        vm.section = .diary; vm.selectedFolderFilter = "ALL"; vm.drawerOpen = false
                    }

                    ForEach(vm.book.folders) { folder in
                        let c = vm.book.diaries.filter { $0.folderId == folder.id }.count
                        let isCap = folder.id == MemoryBookStore.folderCaptures
                        drawerNavRow(
                            icon: isCap ? "camera.viewfinder" : "folder",
                            title: folder.name,
                            count: "\(c)",
                            active: vm.section == .diary && vm.selectedFolderFilter == folder.id,
                            accentIcon: isCap,
                            indented: true
                        ) {
                            vm.section = .diary; vm.selectedFolderFilter = folder.id; vm.drawerOpen = false
                        }
                    }

                    Rectangle().fill(p.hairline).frame(height: 0.8).padding(.vertical, 8).padding(.horizontal, 14)

                    drawerNavRow(icon: "sparkles", title: "AI 记忆库", count: "\(vm.book.totalMemoryEntryCount())", active: vm.section == .memory && vm.memorySubTab == .briefing, accentIcon: true) {
                        vm.section = .memory; vm.memorySubTab = .briefing; vm.drawerOpen = false
                    }

                    let pendingCount = vm.book.briefings.filter { !$0.done }.count
                    drawerNavRow(icon: "checklist", title: "行动简报", count: "\(pendingCount)", active: vm.section == .memory && vm.memorySubTab == .briefing, indented: true) {
                        vm.section = .memory; vm.memorySubTab = .briefing; vm.drawerOpen = false
                    }
                    drawerNavRow(icon: "heart", title: "偏好", count: "\(MemoryBookStore.countSheetEntries(vm.book.prefSheet))", active: vm.section == .memory && vm.memorySubTab == .preference, indented: true) {
                        vm.section = .memory; vm.memorySubTab = .preference; vm.drawerOpen = false
                    }
                    drawerNavRow(icon: "clock", title: "习惯与常用", count: "\(MemoryBookStore.countSheetEntries(vm.book.habitSheet))", active: vm.section == .memory && vm.memorySubTab == .habit, indented: true) {
                        vm.section = .memory; vm.memorySubTab = .habit; vm.drawerOpen = false
                    }
                    drawerNavRow(icon: "bookmark", title: "约定", count: "\(MemoryBookStore.countSheetEntries(vm.book.promiseSheet))", active: vm.section == .memory && vm.memorySubTab == .promise, indented: true) {
                        vm.section = .memory; vm.memorySubTab = .promise; vm.drawerOpen = false
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
            }

            Rectangle().fill(p.hairline).frame(height: 0.8)

            // Bottom Thumb Zone (1:1 Android)
            VStack(spacing: 4) {
                drawerNavRow(icon: "fish.fill", title: "\(vm.config.petName) · 陪伴屋 & 画中画", count: vm.pipController.isPiPActive ? "悬浮中" : nil, active: vm.section == .petStage, accentIcon: true) {
                    vm.section = .petStage; vm.drawerOpen = false
                }
                drawerNavRow(icon: "bubble.left.and.bubble.right.fill", title: "\(vm.config.petName)对话", count: vm.section == .chat ? "当前" : "\(vm.book.messages.count)", active: vm.section == .chat) {
                    vm.section = .chat; vm.drawerOpen = false
                }
                Rectangle().fill(p.hairline).frame(height: 0.8).padding(.vertical, 4).padding(.horizontal, 12)
                drawerNavRow(icon: "calendar.badge.clock", title: "日历与本地备份", count: nil, active: vm.section == .calendar) {
                    vm.section = .calendar; vm.drawerOpen = false
                }
                drawerNavRow(icon: "slider.horizontal.3", title: "AI、人设与语音设置", count: nil, active: false) {
                    vm.drawerOpen = false
                    withAnimation(.easeOut(duration: 0.22)) { vm.showAiSettings = true }
                }
                drawerNavRow(icon: "trash", title: "清空对话记录", count: nil, active: false) {
                    vm.drawerOpen = false
                    showClearConfirm = true
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
        }
        .background(p.surface.ignoresSafeArea())
        .shadow(color: .black.opacity(0.18), radius: 18, x: 4)
    }

    private func drawerNavRow(icon: String, title: String, count: String?, active: Bool, accentIcon: Bool = false, indented: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(active || accentIcon ? p.accent : p.inkSecondary)
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: 14, weight: active ? .semibold : .regular))
                    .foregroundColor(active ? p.accent : p.ink)
                    .lineLimit(1)
                Spacer()
                if let c = count {
                    Text(c)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(active ? p.accent : p.inkMuted)
                        .padding(.horizontal, c == "当前" ? 7 : 0)
                        .padding(.vertical, c == "当前" ? 2 : 0)
                        .background(c == "当前" ? p.accentSoft : .clear, in: Capsule())
                }
            }
            .padding(.leading, indented ? 24 : 12)
            .padding(.trailing, 12)
            .frame(height: 38)
            .background(active ? p.accentSoft : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    // MARK: - Modals

    private var moveFolderModal: some View {
        NavigationStack {
            List(vm.book.folders) { folder in
                Button(folder.name) {
                    vm.batchMoveSelectedDiaries(to: folder.id)
                    showMoveFolderSheet = false
                }
            }
            .navigationTitle("移动到文件夹")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showMoveFolderSheet = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var newDiaryModal: some View {
        NavigationStack {
            Form {
                TextField("标题", text: $newDiaryTitle)
                TextEditor(text: $newDiaryContent).frame(minHeight: 160)
            }
            .navigationTitle("新建日记")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { showNewDiarySheet = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        vm.addDiaryQuick(title: newDiaryTitle, content: newDiaryContent, folderId: vm.selectedFolderFilter)
                        newDiaryTitle = ""; newDiaryContent = ""
                        showNewDiarySheet = false
                    }
                }
            }
        }
    }
}

struct DiaryDetailSheet: View {
    @EnvironmentObject private var vm: YuzaiAppViewModel
    @Environment(\.dismiss) private var dismiss
    let entry: MemoryDiaryEntry
    let palette: MemoryBookPalette

    @State private var title: String
    @State private var content: String
    @State private var aiReadable: Bool
    @State private var pinned: Bool

    init(entry: MemoryDiaryEntry, palette: MemoryBookPalette) {
        self.entry = entry
        self.palette = palette
        _title = State(initialValue: entry.title)
        _content = State(initialValue: entry.content)
        _aiReadable = State(initialValue: entry.aiReadable)
        _pinned = State(initialValue: entry.pinned)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let imgId = entry.imageId, let uiImg = MemoryBookStore.shared.loadImage(imageId: imgId) {
                        Image(uiImage: uiImg)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 280)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    TextField("标题", text: $title)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(palette.ink)
                    Toggle("授权 AI 可读（关闭则仅自己私密可见）", isOn: $aiReadable)
                        .font(.system(size: 13.5))
                    Toggle("置顶显示", isOn: $pinned)
                        .font(.system(size: 13.5))
                    TextEditor(text: $content)
                        .font(.system(size: 15))
                        .frame(minHeight: 220)
                        .padding(10)
                        .background(palette.surfaceSubtle, in: RoundedRectangle(cornerRadius: 12))
                }
                .padding(16)
            }
            .navigationTitle("记录详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if let idx = vm.book.diaries.firstIndex(where: { $0.id == entry.id }) {
                            vm.book.diaries[idx].title = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "无标题日记" : title
                            vm.book.diaries[idx].content = content
                            vm.book.diaries[idx].aiReadable = aiReadable
                            vm.book.diaries[idx].pinned = pinned
                            vm.book.diaries[idx].updatedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
                        }
                        dismiss()
                    }
                }
            }
        }
    }
}

# 鱼仔桌宠 iOS / iPadOS 原型（YuzaiPet）

专为 **Windows 电脑 + 免费 GitHub Actions 云端 macOS 编译 + 免费 Apple ID 侧载到未越狱 iPad/iPhone** 打造的 0 成本起步工程。

## 已内置功能

- **6 套鱼嘟嘟 Lottie 矢量活体动作**：`idle`（待机）、`walk`（走路）、`happy`（开心）、`talk`（说话）、`sleep`（睡觉）、`music`（听歌），与安卓版 `.yzpet` 共享同一套矢量资产。
- **陪伴屋自由漫游与手势交互**：支持安全区自由散步、拖拽换位、轻点互动、气泡回应、中文 `AVSpeechSynthesizer` 语音播报与退后台自动暂停省电。
- **AI 助手与本地长期记忆本**：支持免 Key 演示模式，也支持填入自带 API Key（DeepSeek / 豆包方舟 / 通义千问 / OpenAI 兼容接口）；聊天中说「记住...」会自动写入本地记忆本并在后续对话注入上下文。
- **内置主题中心**：海盐晴空、暖杏奶咖、薄荷微风、深海静谧 4 套一键切换，自动同步明暗外观。

## Windows 0 成本打包并装到 iPad（3 步）

1. **上传到免费 GitHub 仓库**
   - 在 GitHub 新建一个公开或私有仓库（建议公开仓库以享免费无限 macOS 构建分钟数）。
   - 将本目录所有文件（务必包含隐藏目录 `.github/workflows/build-ios.yml`）上传到仓库根目录。
2. **云端免费编译无签名 IPA**
   - 打开仓库顶部的 **Actions** → 左侧点击 **Build iOS Unsigned IPA** → 点击 **Run workflow**（首次 push 也会自动触发）。
   - 等待约 2~3 分钟构建完成，在页面底部的 **Artifacts** 下载 `YuzaiPet-iOS-unsigned-ipa.zip` 并解压得到 `YuzaiPet-iOS-unsigned.ipa`。
3. **用 Sideloadly 免费签名装进 iPad**
   - 在 Windows 安装免费的 [Sideloadly](https://sideloadly.io/)（如提示缺驱动，可在 Microsoft Store 免费安装 **Apple Devices**）。
   - 数据线连接 iPad → 打开 Sideloadly → 拖入 `YuzaiPet-iOS-unsigned.ipa` → 输入免费 Apple ID → 点击 **Start**。
   - 首次安装会触发 iPad 显示「开发者模式」：前往 iPad **设置 → 隐私与安全 → 开发者模式** 开启并重启，再到 **设置 → 通用 → VPN 与设备管理** 信任你的 Apple ID 证书即可运行。

> **7 天续签说明**：免费 Apple ID 签名有效期为 7 天，到期前或到期后用 Sideloadly 重新点一次 Start 覆盖签名即可续签 7 天，应用内的记忆本与设置数据**不会丢失**，全程 \$0 费用。

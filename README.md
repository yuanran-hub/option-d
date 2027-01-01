# 查词 · Mac 上的即时查词浮窗

**复制英文，按 ⌥D，中文释义就浮在原文旁。** 在网页、PDF 或电子书里遇到生词，手不用离开键盘。看懂了，按 Esc 接着读。词典随 App 安装，断网也能查，收录和补例句都在后台进行。

[**下载查词 1.15 for Mac（DMG · 41.6 MB）**](https://github.com/yuanran-hub/option-d/raw/refs/heads/mac-download/Chaci.dmg) · [安装和上手](#安装) · [使用截图](#使用截图) · [生词图谱](#生词图谱) · [校验值](https://github.com/yuanran-hub/option-d/blob/mac-download/SHA256SUMS) · [版本记录](https://github.com/yuanran-hub/option-d/releases)

macOS 26 及以上 · 支持 Apple 芯片与 Intel · 免费开源

## 使用截图

**复制一个词，按 ⌥D。** 查 `glimpse`，音标和释义一起出现。切回网页，浮窗还在。按 Esc 收起，或在浮窗里按 ⌘F 接着查。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/single-dark.png">
  <img src="assets/single-word.png" width="502" alt="浮窗显示 glimpse 的音标和中文释义">
</picture>

<details>
<summary>有多快？在一台 Apple M2 Mac 上，200 次单词查询的中位耗时约 10 毫秒。</summary>

在 1.14 版浮窗和本机查词服务就绪后，预热 5 次，再逐个查询 200 个带本地例句的不同单词。计时从浮窗收到文本开始，到释义填入并完成布局为止。中位数 10.4 毫秒，95% 的查询在 25.6 毫秒内完成，最慢一次约 613 毫秒。计时不含首次启动、系统派发快捷键、读取剪贴板和屏幕刷新。不同机器和系统负载下会有差异。

1.15 的通用安装包包含生词图谱和首次使用教程，大小为 **41.6 MB**。词典和例句仍在本机，第一次查词也不用等词库下载。

</details>

**每个词都认识，连起来却读不懂？** 把整句复制过来，按 ⌥D，点哪个词就查哪个。比如 `She turned the offer down after reading the contract.`，点浮窗里的 `turn down`，隔着两个词的 `turned` 和 `down` 会一起亮起。这句话说的是她看完合同后**拒绝**了这份邀约。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/phrase-dark.png">
  <img src="assets/phrase.png" width="502" alt="原句中的 turned 和 down 同时高亮，浮窗显示 turn down 和释义「拒绝」">
</picture>

[看一下刚复制整句时的浮窗](assets/lookup.png) · 也可以直接拖选连续的几个词，或复制词典收录的完整短语，按 ⌥D 查释义。

**下次复习，还能看见当时那句话。** 在浮窗按 ⌘B，或从菜单栏的「词」打开生词本。再遇到同一个词，新原句会添在同一词条下。按住空格看释义，松开遮住，用方向键切词。选中的词会留在列表中央。时间和字母都支持正序、倒序，想打乱顺序就选「随机顺序」或点「重新洗牌」。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/notebook-dark.png">
  <img src="assets/notebook.png" width="740" alt="生词本将两句原文归在 turn down 下，释义默认遮住，按住空格查看">
</picture>

## 生词图谱

**从一个词，找到一群相关的词。** 打开生词本，切到「图谱」。把指针移到圆点上看简明释义，点一下固定，再点词条看完整解释、原句和关联词。想从某个词开始，可以用左下角的词表直接定位。

<img src="assets/word-map.png" width="810" alt="图谱示例，melody 与音乐相关的词聚在一起，旁边显示中文释义">

图里只出现自己收录的词。颜色表示大致的语义分组，连线表示较强的关联，灰点表示暂时难以判断。上图用示例词演示。分组在 Mac 本机完成，查词浮窗无需等待图谱计算。

点错收录了熟词？在详情窗点「删除」，词条和它的原文记录会一起从生词本移除。工具栏的「撤销删除」可恢复最近一次删除。按 Esc 能逐层返回。

## 安装

1. 打开下载的磁盘映像，把「查词」拖到「应用程序」。
2. 从「应用程序」打开「查词」。新用户第一次打开会看到一页教程，点示例里的 `offer` 或 `turn down` 就能试用。示例不会写进生词本。按 Esc 可跳过，从菜单栏「词 → 使用教程」可随时重看。
3. 在网页上复制一个英文单词，同时按 **Option 和 D**。复制整句也可以，点浮窗中的词查释义。想开机后随时查词，可将「查词」加入 macOS 登录项。登录后只在菜单栏显示「词」。

<details>
<summary>看看首次使用教程</summary>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/quick-start-dark.png">
  <img src="assets/quick-start.png" width="474" alt="首次使用教程，复制英文按 Option 加 D 查词，可用英文示例练习点词或查短语">
</picture>

</details>

升级时先在菜单栏的「词」中退出旧版，再把新版拖到「应用程序」并选择替换。若使用 1.10 或更早的公开版，替换前先把旧 App 改名为「查词」。生词本单独保存在本机，升级后会自动载入。

公开版尚未经过 Apple 公证。如果首次打开时系统提示无法验证开发者，请先确认文件来自本仓库，再到「系统设置 → 隐私与安全性」找到「查词」，点「仍要打开」。[Apple 官方说明](https://support.apple.com/zh-cn/102445)

## 词典与生词本

- **查释义**用本机 ECDICT 英汉词典。应用只在你主动查词时读取剪贴板。遇到本机未收录的短语，可以点「联网查短语」在有道查询所选表达。
- **记语境**时，词形依据词典归入原形，同一条原文自动去重。单独查词会优先配上本地 Wordset 例句，缺例句时才在后台用该词向 Free Dictionary API 尝试补充。
- **翻词库**时，可以搜单词、中文或原句，也可以删除词条、撤销删除，或用工具栏导出和备份。

## 数据与许可

个人词条、原句以及 Word、HTML、JSON 导出保存在 `~/Library/Application Support/OptionD/Reading/`。生词本工具栏可导出和备份。

应用代码使用 [MIT 许可证](LICENSE)。ECDICT 使用 MIT 许可证。Wordset 例句按 CC BY-SA 4.0 提供，并保留其 WordNet 声明。构建脚本从指定上游版本提取例句并创建本地索引。在线补充例句保留接口返回的来源与许可信息。[ECDICT](https://github.com/skywind3000/ECDICT) · [Wordset](https://github.com/wordset/wordset-dictionary) · [第三方许可](licenses/)

## 在 Mac 上构建

需要 macOS 26 或更新版本，以及带有 macOS 26 或更新 SDK 的 Xcode Command Line Tools。构建使用命令行工具自带的 Python 3.9 或更新版本。首次构建需要联网下载词典与 Python 依赖。

```sh
git clone https://github.com/yuanran-hub/option-d.git
cd option-d
bash build.sh
open "build/查词.app"
```

制作可分发的通用安装包可运行 `bash build.sh --dmg`，生成的文件在 `build/查词.dmg`。

## 运行测试

完成开发版构建后，可运行查词、洗牌、首次使用和图谱测试。

```sh
PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$PWD/build/查词.app/Contents/Resources/runtime/vendor" \
OPTION_D_DICTIONARY_DATA="$PWD/.build/data" \
  /usr/bin/python3 -m unittest discover -s runtime
xcrun swiftc book/BookData.swift tests/ShuffleTests.swift -o .build/shuffle-tests
.build/shuffle-tests
xcrun swiftc QuickStart.swift ReadingStyle.swift tests/QuickStartTests.swift -o .build/guide-tests
.build/guide-tests
xcrun swiftc -O book/BookData.swift book/MapLayout.swift book/MapSemantics.swift tests/MapTests.swift -o .build/map-tests
.build/map-tests
```

制作 DMG 后，可用临时目录验证磁盘映像、应用签名、查词、短语、删除与撤销、导出和备份。已安装 Rosetta 的 Apple 芯片 Mac 可在命令末尾加 `--both` 同时验证两种架构的查词服务。

```sh
/usr/bin/python3 tests/verify_macos.py "build/查词.dmg"
```

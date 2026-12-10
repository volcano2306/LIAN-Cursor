# LIAN-MOUSE

**[下载 Windows 11 安装程序](https://github.com/volcano2306/LIAN-MOUSE/releases/download/v1.0.1/LIAN-MOUSE-Setup.exe)**　·　**[下载 Mac 版磁盘映像](https://github.com/volcano2306/LIAN-mouse/releases/download/v1.0.1/LIAN-MOUSE-macOS.dmg)**

一套和恋主题光标，包含比心恋 😁🫶、桃桃、奇谈主题的图案和刀叉。Windows 版有 16 种系统指针，Mac 版按系统角色适配，也能在支持抓取的应用里显示张手和握手。

**允许非商业使用、复制、修改和分享，禁止商用。** 分发时须保留署名和许可全文。第三方素材和组件适用各自条款。[完整使用许可](LICENSE)

## Mac 安装

1. 登录有仓库读取权限的 GitHub 账号，下载并打开 **LIAN-MOUSE-macOS.dmg**，把 **LIAN-MOUSE** 拖入「应用程序」或个人「应用程序」文件夹。
2. 从安装位置打开应用，点「启用光标」。默认 40 点，在 2 倍视网膜屏上对应 80 个屏幕像素。应用提供 16–128 点共 18 档，并可创建桌面替身。点「预览光标」可离线查看动效、试按抓手。
3. 点「恢复原光标」可撤销更改。要卸载，先恢复，再把应用和自己创建的替身移到废纸篓。重新登录或系统重置光标后，可再次打开应用启用。

Mac 版内置彩色图案，无需另装光标管理器。遇到无法原样恢复的系统等待彩球时，应用会保留彩球，把敲鼓小猴用在应用繁忙指针上。自行绘制指针的应用可能使用自己的样式。

安装包支持 Intel 和 Apple 芯片，最低为 macOS 15。本版尚未获 Apple 公证，首次打开可能受到系统安全策略限制。已有 Mousecape 的用户也可以导入[独立主题文件](https://github.com/volcano2306/LIAN-mouse/releases/download/v1.0.1/LIAN-MOUSE.cape)。[Apple 的应用安全说明](https://support.apple.com/zh-cn/102445)

### 交给你的智能体安装 Mac 版

```text
请在我当前登录的 Mac 上安装 LIAN-MOUSE macOS 1.0.1。我授权你从私有 GitHub 仓库 volcano2306/LIAN-mouse 的 v1.0.1 发行版下载 LIAN-MOUSE-macOS.dmg 和 SHA256SUMS.txt，使用已有的仓库读取权限。核对系统为 macOS 15 或以上，使用 shasum -a 256 将磁盘映像与清单中对应文件的摘要比对，不一致就停止。只读挂载映像，用 codesign --verify --deep --strict 验证其中的 LIAN-MOUSE.app，复制到我指定的应用目录，未指定时使用 ~/Applications。若目标已有应用，先核实它是同一应用再更新。卸载磁盘映像并用 Finder 正常打开安装后的应用；若 macOS 拦截，向我报告系统提示，保留系统安全设置。点击「启用光标」并创建桌面替身；若使用应用的命令行入口，可在应用已获本机允许运行后，执行其 Contents/MacOS/LIAN-MOUSE --apply 40，再用 --status 核对。最后告诉我安装位置、实际启用状态、尺寸以及如何恢复原光标。
```

Mac 版的光标注册和主题格式参考 Mousecape，相关代码仅供个人非商业使用，许可随应用提供。[Mousecape 许可](src/macos/Mousecape-LICENSE.txt)

## Windows 安装

1. 登录有仓库读取权限的 GitHub 账号，下载 **LIAN-MOUSE-Setup.exe**。安装程序已包含光标、设置面板和离线预览。
2. 双击 EXE，选择安装目录，完成安装。首次安装默认启用 80 像素的「彩色兼容」。覆盖安装会沿用已有选择。
3. 双击桌面的 **LIAN-MOUSE**，可切换「彩色兼容」和「反色箭头」、调整尺寸，或恢复安装前的光标。如需卸载，在 Windows「设置 → 应用 → 安装的应用」中选择 LIAN-MOUSE。

滑块提供 32–256 像素共 18 档。数字表示图案光标的屏幕像素，旁边显示系统默认指针的预计尺寸，约为图案的三分之二。例如在 200% 显示缩放下，80 像素档对应约 54 像素的默认指针。启用主题时，登录后会刷新一次尺寸。

![LIAN-MOUSE 的 17 种光标展示](images/gallery.png)

![小猴等待、字标后台运行和抓手按住松开的动效](images/motion.gif)

## 交给你的智能体安装

将下面整段复制给能操作你 Windows 电脑的智能体。它可以使用你指定的安装目录，也可以沿用安装程序的默认位置。

```text
请在我当前登录的 Windows 电脑上安装 LIAN-MOUSE v1.0.1。我授权你下载并运行这个版本的安装程序，并保留它创建的桌面快捷方式。

1. 从 GitHub 私有仓库 volcano2306/LIAN-MOUSE 的 v1.0.1 发行版下载 LIAN-MOUSE-Setup.exe 到临时目录。若已登录 GitHub CLI，可用 gh release download v1.0.1 --repo volcano2306/LIAN-MOUSE --pattern LIAN-MOUSE-Setup.exe --dir "<临时目录>"。也可用我已经登录 GitHub 的浏览器打开 https://github.com/volcano2306/LIAN-MOUSE/releases/tag/v1.0.1 下载同名附件。如果账号没有仓库读取权限，请告诉我需要项目访问权限。
2. 使用 PowerShell 的 Get-FileHash -Algorithm SHA256 核对 EXE。这个版本应为 1362aea4640248e4f774ea0218862fc4e5289e8597f247d590079ef982e30da3。如不一致，请停止。
3. 以当前用户身份运行安装程序并等待退出。没有指定安装目录时，可执行 $p = Start-Process -FilePath $exe -ArgumentList '/S' -Wait -PassThru，其中 $exe 为已校验文件的完整路径。如果我指定了安装目录，先把它转为绝对路径并存入 $dir，再将参数写成 -ArgumentList ("/S /D=" + $dir)，让 /D= 及目录位于命令行末尾。读取 $p.ExitCode，只有 0 表示成功。
4. 确认当前用户桌面存在 LIAN-MOUSE.lnk。从当前用户的卸载登记 HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\LIAN-MOUSE 读取 DisplayVersion、InstallLocation 和 InstalledRuntime。确认版本为 1.0.1，再用 Windows PowerShell 运行该运行目录的 CursorTheme.ps1 -Action GetState -Json，读取当前是否启用、样式和尺寸。升级时尊重我之前的开关状态。最后告诉我实际安装目录、光标状态，以及从哪里恢复原光标。
```

此版本安装包未使用代码签名证书。

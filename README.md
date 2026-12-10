# LIAN-MOUSE

**[下载安装程序 · Windows 11](https://github.com/volcano2306/LIAN-MOUSE/releases/download/v1.0.0/LIAN-MOUSE-Setup.exe)**　[查看发行版](https://github.com/volcano2306/LIAN-MOUSE/releases/tag/v1.0.0)

一套和恋主题的 Windows 光标，包含比心恋 😁🫶、桃桃、奇谈主题的图案和刀叉。安装后可使用 16 种系统指针，离线预览里还有一只按下会合拢的抓手。

## 安装和使用

1. 登录有仓库读取权限的 GitHub 账号，下载 **LIAN-MOUSE-Setup.exe**。安装程序已包含光标、设置面板和离线预览。
2. 双击 EXE，选择安装目录，完成安装。首次安装默认启用 80 像素的「彩色兼容」。覆盖安装会沿用已有选择。
3. 双击桌面的 **LIAN-MOUSE**，可切换「彩色兼容」和「反色箭头」、调整尺寸，或恢复安装前的光标。如需卸载，在 Windows「设置 → 应用 → 安装的应用」中选择 LIAN-MOUSE。

滑块提供 32–256 像素共 18 档。数字表示图案光标的屏幕像素，旁边显示系统默认指针的预计尺寸，约为图案的三分之二。例如在 200% 显示缩放下，80 像素档对应约 54 像素的默认指针。启用主题时，登录后会刷新一次尺寸。

![LIAN-MOUSE 的 17 种光标展示](images/gallery.png)

![小猴等待、字标后台运行和抓手按住松开的动效](images/motion.gif)

## 交给你的智能体安装

将下面整段复制给能操作你 Windows 电脑的智能体。它可以使用你指定的安装目录，也可以沿用安装程序的默认位置。

```text
请在我当前登录的 Windows 电脑上安装 LIAN-MOUSE v1.0.0。我授权你下载并运行这个版本的安装程序，并保留它创建的桌面快捷方式。

1. 从 GitHub 私有仓库 volcano2306/LIAN-MOUSE 的 v1.0.0 发行版下载 LIAN-MOUSE-Setup.exe 到临时目录。若已登录 GitHub CLI，可用 gh release download v1.0.0 --repo volcano2306/LIAN-MOUSE --pattern LIAN-MOUSE-Setup.exe --dir "<临时目录>"。也可用我已经登录 GitHub 的浏览器打开 https://github.com/volcano2306/LIAN-MOUSE/releases/tag/v1.0.0 下载同名附件。如果账号没有仓库读取权限，请告诉我需要项目访问权限。
2. 使用 PowerShell 的 Get-FileHash -Algorithm SHA256 核对 EXE。这个版本应为 6d5bb6ff237e0c2713a5abcf6e212c3211f5cef96a6c6522ecdfe509f3e0e656。如不一致，请停止。
3. 以当前用户身份运行安装程序并等待退出。没有指定安装目录时，可执行 $p = Start-Process -FilePath $exe -ArgumentList '/S' -Wait -PassThru，其中 $exe 为已校验文件的完整路径。如果我指定了安装目录，先把它转为绝对路径并存入 $dir，再将参数写成 -ArgumentList ("/S /D=" + $dir)，让 /D= 及目录位于命令行末尾。读取 $p.ExitCode，只有 0 表示成功。
4. 确认当前用户桌面存在 LIAN-MOUSE.lnk。从当前用户的卸载登记 HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\LIAN-MOUSE 读取 DisplayVersion、InstallLocation 和 InstalledRuntime。确认版本为 1.0.0，再用 Windows PowerShell 运行该运行目录的 CursorTheme.ps1 -Action GetState -Json，读取当前是否启用、样式和尺寸。升级时尊重我之前的开关状态。最后告诉我实际安装目录、光标状态，以及从哪里恢复原光标。
```

此版本安装包未使用代码签名证书。

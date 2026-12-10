# LIAN-MOUSE

一套 Windows 光标主题，包含 16 种系统指针和一对拖拽抓手。箭头随背景反色，刀叉与丝带交叉成准星，字标中的 **I** 就是文本插入光标。

![LIAN-MOUSE 光标全览，包括文本选择、方向调整和抓手](images/gallery.png)

![等待、后台运行和按住抓取的动态演示](images/motion.gif)

## 预览与使用

1. [下载 ZIP](https://github.com/volcano2306/LIAN-MOUSE/archive/refs/heads/main.zip) 并完整解压。
2. 打开 `preview.html` 即可离线试用。在文字框内查看文本光标，按住并拖动「拖动我」可看到抓手合拢，松开后张开。
3. 双击 `安装光标.cmd` 启用主题。需要切回时，双击 `恢复原光标.cmd`，即可恢复启用前的指针和尺寸。

## 尺寸控制面板

面板提供皮肤开关和灰色滑块，可在 **32–128 像素**间按 8 像素调节，共 13 档。面板以源码提供，使用 Windows 自带的 .NET Framework 编译器。在解压后的目录打开 PowerShell，运行下列命令，然后双击生成的 `LIAN-MOUSE.exe`。

```powershell
powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File .\panel\build.ps1
```

网页接入抓手时，可引入 `grab.css`，给可拖动元素添加 `lian-grab` 类。脚本接管拖拽时，在按住期间添加 `is-grabbing` 类，松开后移除。

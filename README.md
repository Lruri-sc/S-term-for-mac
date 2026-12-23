# S-term

一个 macOS 终端，可以用不等宽的字体，比如手写体和书法体。用 Swift 写成，基于 AppKit 和 CoreText。

## 特点

- 每个字按字体本身的宽度排，不挤进等宽的格子。带表格线、色块或背景色的行按列对齐，表格和全屏程序的界面仍然整齐。
- 自带 Faraco Hand、Dudu Calligraphy 和方正喵呜三款字体，图标字符由 Symbols Nerd Font 补上。
- 字体、字号、行高、颜色、光标和背景图都可以改。
- 输入法正在输入的文字直接显示在光标处。
- 支持查找。按住 Cmd 点击可以打开链接，把文件拖进窗口会插入它的路径。
- 支持真彩色、鼠标操作和 OSC 8 超链接。
- 窗口标题写着当前目录和正在跑的程序。程序自己给窗口起了名字的话，用它起的。
- 新窗口从当前窗口所在的目录开始。把文件夹拖到 Dock 图标上，会在那里开一个窗口。
- 关窗或退出时如果还有程序在跑，会先问一声。tmux 和 screen 不问，它们关窗后还在。
- 程序响铃时如果正在用别的 app，Dock 图标会跳一下。

## 构建

用 Xcode 27 构建，不用另外安装依赖：

```bash
xcodebuild -project S-term.xcodeproj -scheme S-term -configuration Release -derivedDataPath build
```

构建好的 app 在 `build/Build/Products/Release/S-term.app`。也可以用 Xcode 打开 `S-term.xcodeproj` 直接运行。

最低支持 macOS 13，Apple 芯片和 Intel 通用。目前只在 Apple 芯片的 macOS 27 上测过。

## 配置

配置文件是 `~/chloe-term/config.txt`，JSON 格式，第一次启动时自动生成。改完保存，开着的窗口马上跟着变。

| 配置项 | 默认值 | 说明 |
|---|---|---|
| `fontFamily` | `"\"Faraco Hand\", \"Sue Ellen Francisco\", sans-serif"` | 字体，写法和 CSS 的 `font-family` 一样，缺字时依次往后找 |
| `fontSize` | `"22px"` | 字号，单位只能是 `px` |
| `lineHeight` | `"1.3"` | 行高，字号的倍数 |
| `cursorWidth`、`cursorHeight` | `"10px"`、`"20px"` | 光标的宽和高 |
| `cursorTranslateY` | `"-5px"` | 光标上下移动的距离，负数往上 |
| `cursorColor` | `"#444444"` | 光标颜色 |
| `textColor`、`backgroundColor` | `"#000000"`、`"#ffffff"` | 文字和背景的颜色 |
| `backgroundImage` | `""` | 背景图的路径，相对路径从 `~/chloe-term/` 算起 |
| `scrollback` | `1200` | 屏幕上方保留多少行历史 |
| `palette` | 内置配色 | 16 个 `"#rrggbb"`，前 8 个是普通颜色，后 8 个是亮色 |

写错的地方会列在窗口右上角，点一下就收起来。某一项写错了，只有那一项退回默认值，其余照常生效；整份都读不了，比如少了个逗号，会说明是第几行，改好之前接着用原来的配置。

## 快捷键

| 快捷键 | 作用 |
|---|---|
| Cmd+N、Cmd+W | 新建、关闭窗口 |
| Cmd+C、Cmd+V、Cmd+A | 复制、粘贴、全选 |
| Cmd+K | 清空屏幕和历史 |
| Cmd+F | 查找 |
| Cmd+G、Shift+Cmd+G | 下一处、上一处 |
| Cmd+加号、Cmd+减号、Cmd+0 | 放大、缩小、恢复字号，只影响当前窗口 |
| Cmd+点击 | 打开链接 |
| Cmd+←、Cmd+→ | 光标到行首、行尾 |
| Cmd+Delete | 删掉整行，bash 里只删光标前面的 |
| Shift+回车 | 在能写多行的输入框里换行，在 shell 里和回车一样 |
| Option+其他键 | 作为 Meta 键发给程序 |

## 代码结构

`S-term/` 是 app 本身，包括入口、`Info.plist`、图标和字体。其余代码都在 Swift 包 `Core/` 里：

| 模块 | 内容 |
|---|---|
| `TerminalEngine` | 解析转义序列，维护屏幕和历史内容，移植自 xterm.js 6 |
| `TextStack` | 选字体、确定字形、测量宽度 |
| `Raster` | 画像素：字形、渐变、装饰线、色彩空间 |
| `RowLayout` | 把终端的一行排成文字和图形，再画出来 |
| `TerminalSurface` | 一个窗口里的终端：滚动、选择、查找、链接、鼠标、缩放 |
| `TerminalHost` | 读配置文件，启动和管理 shell |
| `InputLogic` | 按键、鼠标、粘贴、链接的规则，不依赖 AppKit |
| `TerminalUI` | 视图：接收系统事件，显示画面 |
| `AppShell` | 窗口、菜单、启动和退出 |
| `Basics`、`CICU`、`CPTY` | 公用类型，以及调用系统 ICU 和伪终端的 C 代码 |

## 测试

```bash
cd Core && swift test
```

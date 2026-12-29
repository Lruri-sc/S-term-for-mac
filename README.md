# S-term

[English](README.en.md)

macOS 上的终端，可以用手写体这类不等宽的字体。

<img src="docs/screenshot.png" width="800" alt="S-term 截图">

btop、vim 这类全屏程序也适配了，边框和分栏会按列对齐：

<img src="docs/btop.png" width="800" alt="在 S-term 里运行 btop">

## 编译

需要 Xcode 27。最低支持 macOS 13，只在 macOS 27 上试过。

```bash
xcodebuild -project S-term.xcodeproj -scheme S-term -configuration Release -derivedDataPath build
```

编好的 app 在 `build/Build/Products/Release/S-term.app`。测试在 `Core` 目录里跑 `swift test`。

## 配置

配置文件是 `~/chloe-term/config.txt`，第一次启动时生成，改完保存就生效。

| 配置项 | 说明 |
|---|---|
| `fontFamily` | 字体，写法和 CSS 一样。自带 `Dudu Calligraphy` 和 `Faraco Hand` |
| `fontSize` | 字号，比如 `"22px"` |
| `lineHeight` | 行高，字号的倍数 |
| `textColor`、`backgroundColor` | 文字和背景的颜色 |
| `backgroundImage` | 背景图的路径，相对路径从 `~/chloe-term/` 算起 |
| `cursorWidth`、`cursorHeight`、`cursorTranslateY` | 光标的宽、高、上下位置 |
| `cursorColor` | 光标的颜色 |
| `scrollback` | 保留多少行历史 |
| `palette` | 终端的 16 种颜色，写成 `["#rrggbb", ...]` |

`cursorColor` 和 `palette` 在生成的文件里没有，要用就自己加。

## 快捷键

新建、关闭、复制、粘贴、查找、缩放和别的 app 一样。另外还有：

| 按键 | 作用 |
|---|---|
| Cmd+K | 清空屏幕和历史 |
| Cmd+点击 | 打开链接或文件 |
| Cmd+←、Cmd+→ | 到行首、行尾 |
| Cmd+Delete | 删掉整行，等于 Ctrl+U |
| Shift+回车 | 在能写多行的输入框里换行 |
| Option+其他键 | 当 Meta 键用 |

## 许可证

[MIT](LICENSE)。自带的字体不在内，版权归各自的作者。

# S-term

[中文](README.md)

A terminal for macOS that can use proportional fonts, such as handwriting.

<img src="docs/screenshot.png" width="800" alt="S-term screenshot">

Full-screen programs such as btop and vim work too. Borders and columns stay aligned:

<img src="docs/btop.png" width="800" alt="btop running in S-term">

## Build

You need Xcode 27. The app should run on macOS 13 or later, but has only been tried on macOS 27.

```bash
xcodebuild -project S-term.xcodeproj -scheme S-term -configuration Release -derivedDataPath build
```

The app ends up in `build/Build/Products/Release/S-term.app`. To run the tests, run `swift test` in `Core`.

## Configuration

The config file is `~/chloe-term/config.txt`. It is created on first launch, and changes apply when you save it.

| Key | Meaning |
|---|---|
| `fontFamily` | Fonts, written as in CSS. `Dudu Calligraphy` and `Faraco Hand` are included |
| `fontSize` | Font size, such as `"22px"` |
| `lineHeight` | Line height, as a multiple of the font size |
| `textColor`, `backgroundColor` | Text and background colors |
| `backgroundImage` | Path to a background image. Relative paths start from `~/chloe-term/` |
| `cursorWidth`, `cursorHeight`, `cursorTranslateY` | Cursor width, height and vertical offset |
| `cursorColor` | Cursor color |
| `scrollback` | How many lines of history to keep |
| `palette` | The 16 terminal colors, written as `["#rrggbb", ...]` |

`cursorColor` and `palette` are not in the generated file. Add them if you need them.

## Shortcuts

New window, close, copy, paste, find and zoom work as in other apps. There are also:

| Keys | Action |
|---|---|
| Cmd+K | Clear the screen and history |
| Cmd+click | Open a link or a file |
| Cmd+←, Cmd+→ | Go to the start or end of the line |
| Cmd+Delete | Delete the whole line, same as Ctrl+U |
| Shift+Return | New line in input fields that take several lines |
| Option+other keys | Sent as Meta |

## License

[MIT](LICENSE). The bundled fonts are not covered. They belong to their authors.

import RowLayout
import TerminalHost

/// 配置改了，已经开着的窗口跟着变
extension TerminalSurface {
    /// 换上新配置，看上去和重新开一个窗口一样；用户自己放大缩小的那几个像素留着
    public func apply(_ settings: Settings) {
        guard settings != self.settings else { return }
        let old = (settings: self.settings, fontFamily: styles.fontFamily)
        self.settings = settings
        styles = ValidatedStyles(settings, fontZoom: styles.fontZoom)
        colors = PageColors(styles, settings)
        useColors()
        styleGeneration += 1

        if settings.scrollback != old.settings.scrollback {
            terminal.changeScrollback(to: settings.scrollback)
            rows.dropTrimmedRows()
        }
        let hasNewFont = styles.fontFamily != old.fontFamily
        if hasNewFont { measured = nil }
        measureWindow()
        // 每一行里的字是按旧字体的宽度摆的，颜色是按旧调色板取的
        if hasNewFont || settings.palette != old.settings.palette { rows.invalidateAll() }
        requestRender()                            // 光标的大小和颜色

        guard settings.backgroundImage != old.settings.backgroundImage else { return }
        backgroundImage = nil
        loadBackgroundImage()
    }

    func useColors() {
        typesetter.textColor = styles.textColor
        typesetter.pageColor = styles.inverseTextColor
        typesetter.builder.palette = Palette(settings.palette?.map(\.rgb))
    }

    func loadBackgroundImage() {
        guard let path = settings.backgroundImage, !path.isEmpty else { return }
        loadImage(path) { [weak self] image in
            // 图还没读完，配置可能又换了一张
            guard let self, self.settings.backgroundImage == path else { return }
            self.backgroundImage = BackgroundImage(image, devicePixelRatio: self.container.viewport.scale)
            self.requestFrame()
        }
    }
}

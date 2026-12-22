import CoreText
import Foundation

/// 界面语言。通用字体族选哪款、同一个汉字用哪国写法，都由它定。
public struct TextLocale: Hashable {
    /// BCP 47，例如 "zh-CN"
    public let identifier: String

    enum FontRegion { case other, japanese, korean, simplifiedChinese, traditionalChinese }
    let region: FontRegion
    /// OpenType 语言标签，最合适的在前
    let openTypeLanguages: [UInt32]

    public init(_ identifier: String) {
        self.identifier = identifier
        let subtags = identifier.asciiLowercased.replacingOccurrences(of: "_", with: "-").split(separator: "-").map(String.init)
        region = TextLocale.region(subtags)
        openTypeLanguages = TextLocale.openTypeLanguages(subtags)
    }

    /// 原版（Electron）在这台机器上会用的语言：系统首选语言里它带了界面翻译的第一个
    public static var current: TextLocale {
        let supported = [
            "en", "af", "am", "ar", "bg", "bn", "ca", "cs", "da", "de", "el", "en_GB", "es", "es_419", "et", "fa", "fi", "fil", "fr", "gu", "he", "hi",
            "hr", "hu", "id", "it", "ja", "kn", "ko", "lt", "lv", "ml", "mr", "ms", "nb", "nl", "pl", "pt_BR", "pt_PT", "ro", "ru", "sk", "sl", "sr",
            "sv", "sw", "ta", "te", "th", "tr", "uk", "ur", "vi", "zh_CN", "zh_TW"
        ]
        let chosen = Bundle.preferredLocalizations(from: supported, forPreferences: nil).first ?? "en"
        return TextLocale(chosen == "en" ? "en-US" : chosen.replacingOccurrences(of: "_", with: "-"))
    }

    private static func region(_ subtags: [String]) -> FontRegion {
        switch subtags.first {
        case "ja": return .japanese
        case "ko": return .korean
        case "zh": return subtags.contains(where: { ["hant", "tw", "hk", "mo"].contains($0) }) ? .traditionalChinese : .simplifiedChinese
        default: return .other
        }
    }

    /// 全角标点的字形按哪国的习惯摆；不是东亚语言时按简体
    var hanScript: UInt32 {
        switch region {
        case .japanese: return tag("Hrkt")
        case .korean: return tag("Hang")
        case .traditionalChinese, .simplifiedChinese, .other: return tag("Hani")
        }
    }

    private static func openTypeLanguages(_ subtags: [String]) -> [UInt32] {
        guard let language = subtags.first else { return [] }
        if language == "zh" {
            if subtags.contains("hk") { return [tag("ZHH ")] }
            if subtags.contains("mo") { return [tag("ZHTM"), tag("ZHH ")] }
            return [region(subtags) == .traditionalChinese ? tag("ZHT ") : tag("ZHS ")]
        }
        return languages[language] ?? []
    }

    // HarfBuzz 的 hb-ot-tag-table 里，原版带了翻译的那些语言
    private static let languages: [String: [UInt32]] = [
        "af": [tag("AFK ")], "am": [tag("AMH ")], "ar": [tag("ARA ")], "bg": [tag("BGR ")], "bn": [tag("BEN ")], "ca": [tag("CAT ")],
        "cs": [tag("CSY ")], "da": [tag("DAN ")], "de": [tag("DEU ")], "el": [tag("ELL ")], "en": [tag("ENG ")], "es": [tag("ESP ")],
        "et": [tag("ETI ")], "fa": [tag("FAR ")], "fi": [tag("FIN ")], "fil": [tag("PIL ")], "fr": [tag("FRA ")], "gu": [tag("GUJ ")],
        "he": [tag("IWR ")], "hi": [tag("HIN ")], "hr": [tag("HRV ")], "hu": [tag("HUN ")], "id": [tag("IND "), tag("MLY ")], "it": [tag("ITA ")],
        "ja": [tag("JAN ")], "kn": [tag("KAN ")], "ko": [tag("KOR "), tag("KOH ")], "lt": [tag("LTH ")], "lv": [tag("LVI ")],
        "ml": [tag("MAL "), tag("MLR ")], "mr": [tag("MAR ")], "ms": [tag("MLY ")], "nb": [tag("NOR ")], "nl": [tag("NLD ")], "pl": [tag("PLK ")],
        "pt": [tag("PTG ")], "ro": [tag("ROM ")], "ru": [tag("RUS ")], "sk": [tag("SKY ")], "sl": [tag("SLV ")], "sr": [tag("SRB ")],
        "sv": [tag("SVE ")], "sw": [tag("SWK ")], "ta": [tag("TAM ")], "te": [tag("TEL ")], "th": [tag("THA ")], "tr": [tag("TRK ")],
        "uk": [tag("UKR ")], "ur": [tag("URD ")], "vi": [tag("VIT ")]
    ]
}

extension GenericFamily {
    /// Chromium 在 macOS 上给每个通用族配的字体，按次序取第一个装了的；空 = 不经过设置，直接按名字找
    func candidates(for region: TextLocale.FontRegion) -> [String] {
        switch (self, region) {
        case (.webkitBody, _): return GenericFamily.standard(for: region)
        case (.serif, .japanese): return ["Hiragino Mincho ProN"]
        case (.serif, .korean): return ["AppleMyungjo"]
        case (.serif, .simplifiedChinese): return ["Songti SC"]
        case (.serif, .traditionalChinese): return ["Songti TC"]
        case (.serif, .other): return ["Times"]
        case (.sansSerif, .other): return ["Helvetica"]
        case (.sansSerif, _): return GenericFamily.standard(for: region)
        case (.monospace, .japanese): return ["Osaka-Mono", "BIZ UDGothic", "Menlo"]
        case (.monospace, _): return ["Menlo"]
        case (.cursive, .simplifiedChinese): return ["Kaiti SC"]
        case (.cursive, .traditionalChinese): return ["Kaiti TC"]
        case (.cursive, _): return ["Apple Chancery"]
        case (.fantasy, _): return ["Impact"]
        case (.systemUI, _), (.math, _): return []
        }
    }

    /// 字体列表都找完之后垫底的标准字体
    static func standard(for region: TextLocale.FontRegion) -> [String] {
        switch region {
        case .other: return ["Times"]
        case .japanese: return ["Hiragino Kaku Gothic ProN"]
        case .korean: return ["Apple SD Gothic Neo"]
        case .simplifiedChinese: return ["PingFang SC", "STHeiti"]
        case .traditionalChinese: return ["PingFang TC", "Heiti TC"]
        }
    }
}

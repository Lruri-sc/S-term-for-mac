import CICU
import Foundation

/// 国际化域名 → xn-- 形式（UTS #46，和浏览器一样用非过渡处理）
enum InternationalDomain {
    static func toASCII(_ domain: String) -> String? {
        // 标准规定纯 ASCII 的只转小写，里面的 xn-- 就算解不开也放行
        if domain.utf8.allSatisfy({ $0 < 0x80 }) { return domain.lowercased() }
        return UTS46.shared?.toASCII(domain)
    }
}

/// UTS #46 的转换器，整个进程一份
private struct UTS46 {
    static let shared = UTS46()

    private let handle: OpaquePointer

    private init?() {
        // CHECK_BIDI | CHECK_CONTEXTJ | NONTRANSITIONAL_TO_ASCII | NONTRANSITIONAL_TO_UNICODE
        var status: Int32 = 0
        guard let handle = uidna_openUTS46(0x04 | 0x08 | 0x10 | 0x20, &status), status <= 0 else { return nil }
        self.handle = handle
    }

    func toASCII(_ domain: String) -> String? {
        let name = Array(domain.utf16)
        var output = [UInt16](repeating: 0, count: 256)
        while true {
            var info = UIDNAInfo()
            info.size = Int16(MemoryLayout<UIDNAInfo>.size)
            var status: Int32 = 0
            let length = Int(uidna_nameToASCII(handle, name, Int32(name.count), &output, Int32(output.count), &info, &status))
            if status == Self.bufferOverflow {
                output = [UInt16](repeating: 0, count: length)
                continue
            }
            guard status <= 0, info.errors & ~Self.toleratedErrors == 0 else { return nil }
            return String(decoding: output.prefix(length), as: UTF16.self)
        }
    }

    private static let bufferOverflow: Int32 = 15
    /// 网址里允许空标签、超长、首尾和第三四位是连字符（UIDNA_ERROR_EMPTY_LABEL … UIDNA_ERROR_HYPHEN_3_4）
    private static let toleratedErrors: UInt32 = 0x3F
}

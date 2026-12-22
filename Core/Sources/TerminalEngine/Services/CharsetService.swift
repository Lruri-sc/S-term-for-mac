/// 当前字符集状态（CharsetService）：G0–G3 各自指定了什么、正在用哪一个
final class CharsetService {
    private(set) var glevel = 0
    private(set) var charsets: [Charset?] = [nil, nil, nil, nil]
    /// 正在用的字符集。恢复光标时会被单独改掉，所以不总等于 charsets[glevel]
    var charset: Charset?

    func reset() {
        charset = nil
        charsets = [nil, nil, nil, nil]
        glevel = 0
    }

    func setgLevel(_ g: Int) {
        glevel = g
        charset = charsets[g]
    }

    func setgCharset(_ g: Int, _ charset: Charset?) {
        charsets[g] = charset
        if glevel == g {
            self.charset = charset
        }
    }
}

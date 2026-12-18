import Foundation
import UIKit

// MARK: - 书写方向（对齐上游 utils/lyrics/textDirection.ts）
// 按第一个有方向的字母判断整行方向：阿拉伯、希伯来等文字从右往左写；
// 数字、标点、空白为中性，跳过（对齐 Unicode bidi 首强规则与浏览器 dir="auto"）。

public enum LyricTextDirection: String {
    case ltr
    case rtl
}

private let rtlLetterRegex: NSRegularExpression? = try? NSRegularExpression(
    pattern: "\\p{Script=Arabic}|\\p{Script=Hebrew}|\\p{Script=Syriac}|\\p{Script=Thaana}"
        + "|\\p{Script=Nko}|\\p{Script=Samaritan}|\\p{Script=Mandaic}|\\p{Script=Adlam}"
        + "|\\p{Script=Hanifi_Rohingya}|\\p{Script=Yezidi}",
    options: []
)
private let letterRegex: NSRegularExpression? = try? NSRegularExpression(pattern: "\\p{L}")

private func matches(_ regex: NSRegularExpression?, in char: Character) -> Bool {
    let scalar = String(char)
    let range = NSRange(scalar.startIndex..., in: scalar)
    return regex?.firstMatch(in: scalar, range: range) != nil
}

public enum LyricTextDirectionResolver {
    /// 一行歌词的基准方向；整行处理：RTL 行内的拉丁串/数字不再单独重排（需完整 bidi 算法）。
    public static func resolve(_ text: String) -> LyricTextDirection {
        for char in text {
            guard matches(letterRegex, in: char) else { continue }
            return matches(rtlLetterRegex, in: char) ? .rtl : .ltr
        }
        return .ltr
    }
}

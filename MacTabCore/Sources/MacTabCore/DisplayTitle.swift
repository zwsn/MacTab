import Foundation

/// 面板显示用标题:去首尾空白;超过 maxCharacters 个字符时取前 maxCharacters-1 个字符加 "…"。
public func displayTitle(_ title: String, maxCharacters: Int = 5) -> String {
    guard maxCharacters > 0 else { return "" }
    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.count > maxCharacters else { return trimmed }
    guard maxCharacters > 1 else { return "…" }
    return String(trimmed.prefix(maxCharacters - 1)) + "…"
}

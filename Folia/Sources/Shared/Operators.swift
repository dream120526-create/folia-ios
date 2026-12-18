import Foundation

// MARK: - 自定义运算符声明
// JS `>>>` 为 32 位无符号右移；Swift 无此运算符。声明独立成文件，
// 避免 SourceCrypto 编译失败时连带其它模块报「cannot find operator '>>>'」。
// 实现函数见 SourceCrypto.swift。

infix operator >>> : BitwiseShiftPrecedence
infix operator >>>= : AssignmentPrecedence

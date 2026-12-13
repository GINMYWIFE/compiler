package sysyc

import std.collection.*
import std.convert.*

/*
 * 词法分析器：把 SysY 源文本切分为 Token 序列。
 * 支持：行注释 //、块注释 / * * /、十进制/八进制/十六进制整数、
 * 十进制浮点（含指数）与十六进制浮点（p 指数）、关键字、标识符及全部运算符。
 * 词法错误通过 DiagBag 报告，并跳过出错字符继续分析。
 */
public class Lexer {
    private let src: Array<Rune>
    private let file: String
    private let diags: DiagBag
    private var index: Int64 = 0
    private var line: Int64 = 1
    private var col: Int64 = 1

    public init(source: String, file: String, diags: DiagBag) {
        this.src = source.toRuneArray()
        this.file = file
        this.diags = diags
    }

    private func atEnd(): Bool {
        return index >= src.size
    }

    private func peek(): Rune {
        if (index >= src.size) {
            return r'\0'
        }
        return src[index]
    }

    private func peekAt(offset: Int64): Rune {
        let i = index + offset
        if (i >= src.size) {
            return r'\0'
        }
        return src[i]
    }

    private func advance(): Rune {
        let c = src[index]
        index = index + 1
        if (c == r'\n') {
            line = line + 1
            col = 1
        } else {
            col = col + 1
        }
        return c
    }

    private func here(): Pos {
        return Pos(line, col)
    }

    public func tokenize(): ArrayList<Token> {
        let out = ArrayList<Token>()
        while (true) {
            let t = next()
            out.add(t)
            if (t.kind == TokKind.Eof) {
                break
            }
        }
        return out
    }

    private func next(): Token {
        skipTrivia()
        let start = here()
        if (atEnd()) {
            return Token.simple(TokKind.Eof, "<eof>", start)
        }
        let c = peek()
        if (isDigit(c)) {
            return number(start)
        }
        if (c == r'.' && isDigit(peekAt(1))) {
            return number(start)
        }
        if (isIdentStart(c)) {
            return identOrKeyword(start)
        }
        // 界符与运算符
        if (c == r'(') { advance(); return Token.simple(TokKind.LParen, "(", start) }
        if (c == r')') { advance(); return Token.simple(TokKind.RParen, ")", start) }
        if (c == r'{') { advance(); return Token.simple(TokKind.LBrace, "{", start) }
        if (c == r'}') { advance(); return Token.simple(TokKind.RBrace, "}", start) }
        if (c == r'[') { advance(); return Token.simple(TokKind.LBracket, "[", start) }
        if (c == r']') { advance(); return Token.simple(TokKind.RBracket, "]", start) }
        if (c == r',') { advance(); return Token.simple(TokKind.Comma, ",", start) }
        if (c == r';') { advance(); return Token.simple(TokKind.Semicolon, ";", start) }
        if (c == r'+') { advance(); return Token.simple(TokKind.Plus, "+", start) }
        if (c == r'-') { advance(); return Token.simple(TokKind.Minus, "-", start) }
        if (c == r'*') { advance(); return Token.simple(TokKind.Star, "*", start) }
        if (c == r'/') { advance(); return Token.simple(TokKind.Slash, "/", start) }
        if (c == r'%') { advance(); return Token.simple(TokKind.Percent, "%", start) }
        if (c == r'(') { advance(); return Token.simple(TokKind.LParen, "(", start) }
        if (c == r'=') {
            advance()
            if (peek() == r'=') {
                advance()
                return Token.simple(TokKind.Eq, "==", start)
            }
            return Token.simple(TokKind.Assign, "=", start)
        }
        if (c == r'!') {
            advance()
            if (peek() == r'=') {
                advance()
                return Token.simple(TokKind.Neq, "!=", start)
            }
            return Token.simple(TokKind.Not, "!", start)
        }
        if (c == r'<') {
            advance()
            if (peek() == r'=') {
                advance()
                return Token.simple(TokKind.Le, "<=", start)
            }
            return Token.simple(TokKind.Lt, "<", start)
        }
        if (c == r'>') {
            advance()
            if (peek() == r'=') {
                advance()
                return Token.simple(TokKind.Ge, ">=", start)
            }
            return Token.simple(TokKind.Gt, ">", start)
        }
        if (c == r'&') {
            advance()
            if (peek() == r'&') {
                advance()
                return Token.simple(TokKind.And, "&&", start)
            }
            diags.lex(start, "Invalid character \"&\".")
            return next()
        }
        if (c == r'|') {
            advance()
            if (peek() == r'|') {
                advance()
                return Token.simple(TokKind.Or, "||", start)
            }
            diags.lex(start, "Invalid character \"|\".")
            return next()
        }
        // 非法字符
        let bad = advance()
        diags.lex(start, "Invalid character \"${bad}\".")
        return next()
    }

    private func skipTrivia(): Unit {
        while (!atEnd()) {
            let c = peek()
            if (c.isAsciiWhiteSpace()) {
                advance()
                continue
            }
            if (c == r'/' && peekAt(1) == r'/') {
                while (!atEnd() && peek() != r'\n') {
                    advance()
                }
                continue
            }
            if (c == r'/' && peekAt(1) == r'*') {
                let start = here()
                advance()
                advance()
                var closed = false
                while (!atEnd()) {
                    if (peek() == r'*' && peekAt(1) == r'/') {
                        advance()
                        advance()
                        closed = true
                        break
                    }
                    advance()
                }
                if (!closed) {
                    diags.lex(start, "unterminated block comment")
                }
                continue
            }
            break
        }
    }

    private func identOrKeyword(start: Pos): Token {
        let sb = StringBuilder()
        while (!atEnd() && isIdentPart(peek())) {
            sb.append(advance())
        }
        let text = sb.toString()
        let kind = match (text) {
            case "int" => TokKind.KwInt
            case "float" => TokKind.KwFloat
            case "void" => TokKind.KwVoid
            case "const" => TokKind.KwConst
            case "if" => TokKind.KwIf
            case "else" => TokKind.KwElse
            case "while" => TokKind.KwWhile
            case "break" => TokKind.KwBreak
            case "continue" => TokKind.KwContinue
            case "return" => TokKind.KwReturn
            case _ => TokKind.Identifier
        }
        return Token.simple(kind, text, start)
    }

    private func number(start: Pos): Token {
        let sb = StringBuilder()
        var isFloat = false
        if (peek() == r'0' && (peekAt(1) == r'x' || peekAt(1) == r'X')) {
            sb.append(advance())
            sb.append(advance())
            var sawDigit = false
            while (!atEnd() && isHexDigit(peek())) {
                sb.append(advance())
                sawDigit = true
            }
            // 十六进制浮点：必须有 p 指数
            if (peek() == r'.') {
                isFloat = true
                sb.append(advance())
                while (!atEnd() && isHexDigit(peek())) {
                    sb.append(advance())
                    sawDigit = true
                }
            }
            if (peek() == r'p' || peek() == r'P') {
                isFloat = true
                sb.append(advance())
                if (peek() == r'+' || peek() == r'-') {
                    sb.append(advance())
                }
                while (!atEnd() && isDigit(peek())) {
                    sb.append(advance())
                }
            }
            if (!sawDigit) {
                diags.lex(start, "hexadecimal literal has no digits")
                return Token.intLit(0, sb.toString(), start)
            }
            let text = sb.toString()
            if (isFloat) {
                return Token.floatLit(parseHexFloat(text, start), text, start)
            }
            return Token.intLit(parseHexInt(text, start), text, start)
        }
        while (!atEnd() && isDigit(peek())) {
            sb.append(advance())
        }
        if (peek() == r'.') {
            isFloat = true
            sb.append(advance())
            while (!atEnd() && isDigit(peek())) {
                sb.append(advance())
            }
        }
        if (peek() == r'e' || peek() == r'E') {
            isFloat = true
            sb.append(advance())
            if (peek() == r'+' || peek() == r'-') {
                sb.append(advance())
            }
            if (!isDigit(peek())) {
                diags.lex(start, "exponent has no digits")
            }
            while (!atEnd() && isDigit(peek())) {
                sb.append(advance())
            }
        }
        let text = sb.toString()
        if (isFloat) {
            return Token.floatLit(parseDecFloat(text, start), text, start)
        }
        return Token.intLit(parseDecInt(text, start), text, start)
    }

    private func parseDecInt(text: String, start: Pos): Int64 {
        // 前导 0 表示八进制（SysY/C 约定）
        if (text.size > 1 && text.toRuneArray()[0] == r'0') {
            return parseIntDigits(text[1..], 8, text, start)
        }
        return parseIntDigits(text, 10, text, start)
    }

    private func parseHexInt(text: String, start: Pos): Int64 {
        return parseIntDigits(text[2..], 16, text, start)
    }

    private func parseIntDigits(digits: String, base: Int64, text: String, start: Pos): Int64 {
        var value: UInt64 = 0
        for (c in digits.toRuneArray()) {
            let d: UInt64 = digitValue(c)
            if (d >= UInt64(base)) {
                diags.lex(start, "invalid digit in integer literal '${text}'")
                return 0
            }
            value = value * UInt64(base) + d
        }
        // SysY 的 int 是 32 位，按位截断后再有符号解释
        let low: UInt32 = UInt32(value & 0xFFFFFFFF)
        return Int64(Int32(low))
    }

    private func parseDecFloat(text: String, start: Pos): Float64 {
        try {
            return Float64.parse(text)
        } catch (e: Exception) {
            diags.lex(start, "malformed float literal '${text}'")
            return 0.0
        }
    }

    private func parseHexFloat(text: String, start: Pos): Float64 {
        let _ = start
        // 形如 0x1.8p+1，手动解析：尾数 * 2^指数
        var mantissa: Float64 = 0.0
        var exponent: Int64 = 0
        var i: Int64 = 2
        let runes = text.toRuneArray()
        while (i < runes.size && isHexDigit(runes[i])) {
            mantissa = mantissa * 16.0 + Float64(digitValue(runes[i]))
            i = i + 1
        }
        if (i < runes.size && runes[i] == r'.') {
            i = i + 1
            var scale: Float64 = 1.0 / 16.0
            while (i < runes.size && isHexDigit(runes[i])) {
                mantissa = mantissa + Float64(digitValue(runes[i])) * scale
                scale = scale / 16.0
                i = i + 1
            }
        }
        if (i < runes.size && (runes[i] == r'p' || runes[i] == r'P')) {
            i = i + 1
            var negative = false
            if (i < runes.size && (runes[i] == r'+' || runes[i] == r'-')) {
                negative = runes[i] == r'-'
                i = i + 1
            }
            var exp: Int64 = 0
            while (i < runes.size && isDigit(runes[i])) {
                exp = exp * 10 + Int64(digitValue(runes[i]))
                i = i + 1
            }
            exponent = if (negative) { -exp } else { exp }
        }
        return mantissa * pow2(exponent)
    }

    private func pow2(e: Int64): Float64 {
        var result: Float64 = 1.0
        var k: Int64 = 0
        if (e >= 0) {
            while (k < e) {
                result = result * 2.0
                k = k + 1
            }
        } else {
            while (k < -e) {
                result = result / 2.0
                k = k + 1
            }
        }
        return result
    }
}

func isDigit(c: Rune): Bool {
    return c >= r'0' && c <= r'9'
}

func isHexDigit(c: Rune): Bool {
    return (c >= r'0' && c <= r'9') || (c >= r'a' && c <= r'f') || (c >= r'A' && c <= r'F')
}

func digitValue(c: Rune): UInt64 {
    if (c >= r'0' && c <= r'9') {
        return UInt64(UInt32.parse(c.toString()))
    }
    if (c >= r'a' && c <= r'f') {
        return UInt64(UInt32.parse(c.toString(), radix: 16))
    }
    if (c >= r'A' && c <= r'F') {
        return UInt64(UInt32.parse(c.toString(), radix: 16))
    }
    return 0
}

func isIdentStart(c: Rune): Bool {
    return c == r'_' || (c >= r'a' && c <= r'z') || (c >= r'A' && c <= r'Z')
}

func isIdentPart(c: Rune): Bool {
    return isIdentStart(c) || isDigit(c)
}

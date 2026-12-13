package sysyc

import std.deriving.*

/*
 * SysY 的词法记号定义。保留字、界符/运算符、标识符、整数字面量与浮点字面量，
 * 以及表示输入结束的 EOF 记号。每个记号携带它在源文件中的起始位置。
 */
@Derive[Equatable]
public enum TokKind {
    // 鍏抽敭瀛?
    | KwInt
    | KwFloat
    | KwVoid
    | KwConst
    | KwIf
    | KwElse
    | KwWhile
    | KwBreak
    | KwContinue
    | KwReturn
    // 鏍囪瘑绗︿笌瀛楅潰閲?
    | Identifier
    | IntLiteral
    | FloatLiteral
    // 界符与运算符
    | LParen
    | RParen
    | LBrace
    | RBrace
    | LBracket
    | RBracket
    | Comma
    | Semicolon
    | Plus
    | Minus
    | Star
    | Slash
    | Percent
    | Assign
    | Eq
    | Neq
    | Lt
    | Gt
    | Le
    | Ge
    | And
    | Or
    | Not
    // 输入结束
    | Eof
}

public struct Token {
    public let kind: TokKind
    public let text: String
    public let pos: Pos
    public let intValue: Int64
    public let floatValue: Float64
    public init(kind: TokKind, text: String, pos: Pos, intValue: Int64, floatValue: Float64) {
        this.kind = kind
        this.text = text
        this.pos = pos
        this.intValue = intValue
        this.floatValue = floatValue
    }
    public static func simple(kind: TokKind, text: String, pos: Pos): Token {
        return Token(kind, text, pos, 0, 0.0)
    }
    public static func intLit(value: Int64, text: String, pos: Pos): Token {
        return Token(TokKind.IntLiteral, text, pos, value, 0.0)
    }
    public static func floatLit(value: Float64, text: String, pos: Pos): Token {
        return Token(TokKind.FloatLiteral, text, pos, 0, value)
    }
    public func describe(): String {
        return match (kind) {
            case Eof => "end of file"
            case Identifier => "'${text}'"
            case IntLiteral => "integer literal '${text}'"
            case FloatLiteral => "float literal '${text}'"
            case _ => "'${text}'"
        }
    }
}

public func tokKindName(k: TokKind): String {
    return match (k) {
        case TokKind.KwInt => "INT"
        case TokKind.KwFloat => "FLOAT"
        case TokKind.KwVoid => "VOID"
        case TokKind.KwConst => "CONST"
        case TokKind.KwIf => "IF"
        case TokKind.KwElse => "ELSE"
        case TokKind.KwWhile => "WHILE"
        case TokKind.KwBreak => "BREAK"
        case TokKind.KwContinue => "CONTINUE"
        case TokKind.KwReturn => "RETURN"
        case TokKind.Identifier => "ID"
        case TokKind.IntLiteral => "INT_LITERAL"
        case TokKind.FloatLiteral => "FLOAT_LITERAL"
        case TokKind.LParen => "LPAREN"
        case TokKind.RParen => "RPAREN"
        case TokKind.LBrace => "LBRACE"
        case TokKind.RBrace => "RBRACE"
        case TokKind.LBracket => "LBRACKET"
        case TokKind.RBracket => "RBRACKET"
        case TokKind.Comma => "COMMA"
        case TokKind.Semicolon => "SEMICOLON"
        case TokKind.Plus => "PLUS"
        case TokKind.Minus => "MINUS"
        case TokKind.Star => "STAR"
        case TokKind.Slash => "SLASH"
        case TokKind.Percent => "PERCENT"
        case TokKind.Assign => "ASSIGN"
        case TokKind.Eq => "EQ"
        case TokKind.Neq => "NEQ"
        case TokKind.Lt => "LT"
        case TokKind.Gt => "GT"
        case TokKind.Le => "LE"
        case TokKind.Ge => "GE"
        case TokKind.And => "AND"
        case TokKind.Or => "OR"
        case TokKind.Not => "NOT"
        case TokKind.Eof => "EOF"
    }
}



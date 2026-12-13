package sysyc

import std.collection.*

/*
 * 递归下降语法分析器，按 SysY2022 文法构造 AST。
 * 优先级自低到高：LOrExp → LAndExp → EqExp → RelExp → AddExp → MulExp → UnaryExp → PrimaryExp。
 * 语法错误通过 DiagBag 报告；出错时抛出 ParseAbort 并在同步点恢复，尽量继续分析后续内容。
 */

class ParseAbort <: Exception {
    init() {
        super("parse abort")
    }
}

public class Parser {
    private let tokens: ArrayList<Token>
    private let diags: DiagBag
    private var index: Int64 = 0

    public init(tokens: ArrayList<Token>, diags: DiagBag) {
        this.tokens = tokens
        this.diags = diags
    }

    // ---------------- 记号辅助 ----------------

    private func cur(): Token {
        return tokens[index]
    }

    private func kind(): TokKind {
        return tokens[index].kind
    }

    private func pos(): Pos {
        return tokens[index].pos
    }

    private func bump(): Token {
        let t = tokens[index]
        if (index + 1 < tokens.size) {
            index = index + 1
        }
        return t
    }

    private func check(k: TokKind): Bool {
        return kind() == k
    }

    private func accept(k: TokKind): Bool {
        if (check(k)) {
            bump()
            return true
        }
        return false
    }

    private func expect(k: TokKind, what: String): Token {
        if (check(k)) {
            return bump()
        }
        fail("Missing \"${what}\".")
        return cur()
    }

    private func fail(message: String): Unit {
        diags.syn(pos(), message)
        throw ParseAbort()
    }

    // 出错后跳到同步点：';' 之后，或 '}' 之前，或文件结束
    private func synchronize(): Unit {
        var depth: Int64 = 0
        while (!check(TokKind.Eof)) {
            if (check(TokKind.LBrace)) {
                depth = depth + 1
                bump()
                continue
            }
            if (check(TokKind.RBrace)) {
                if (depth == 0) {
                    return
                }
                depth = depth - 1
                bump()
                continue
            }
            if (check(TokKind.Semicolon) && depth == 0) {
                bump()
                return
            }
            // 跳过出错记号；若当前记号本身是必需的同步点则停止
            bump()
        }
    }

    // ---------------- 编译单元 ----------------

    public func parseCompUnit(): CompUnit {
        let items = ArrayList<Decl>()
        while (!check(TokKind.Eof)) {
            try {
                if (isDeclStart()) {
                    let d = parseDecl()
                    items.add(VarDeclNode(d))
                } else {
                    items.add(parseFuncDef())
                }
            } catch (e: ParseAbort) {
                synchronize()
            }
        }
        return CompUnit(items)
    }

    private func isDeclStart(): Bool {
        if (check(TokKind.KwConst)) {
            return true
        }
        if (check(TokKind.KwInt) || check(TokKind.KwFloat) || check(TokKind.KwVoid)) {
            // int ID (  → 函数定义；其余 → 变量声明
            let isFunc = (index + 2 < tokens.size) && (tokens[index + 1].kind == TokKind.Identifier) && (tokens[index + 2].kind == TokKind.LParen)
            return !isFunc
        }
        return false
    }

    // ---------------- 声明 ----------------

    private func parseBType(): BaseType {
        if (accept(TokKind.KwInt)) {
            return BaseType.Int
        }
        if (accept(TokKind.KwFloat)) {
            return BaseType.Float
        }
        fail("expected type specifier 'int' or 'float', found ${cur().describe()}")
        return BaseType.Int
    }

    private func parseDecl(): VarDecl {
        let start = pos()
        if (accept(TokKind.KwConst)) {
            let base = parseBType()
            let defs = ArrayList<VarDef>()
            defs.add(parseVarDef(true))
            while (accept(TokKind.Comma)) {
                defs.add(parseVarDef(true))
            }
            expect(TokKind.Semicolon, ";")
            return VarDecl(true, base, defs, start)
        }
        let base = parseBType()
        let defs = ArrayList<VarDef>()
        defs.add(parseVarDef(false))
        while (accept(TokKind.Comma)) {
            defs.add(parseVarDef(false))
        }
        expect(TokKind.Semicolon, ";")
        return VarDecl(false, base, defs, start)
    }

    private func parseVarDef(isConst: Bool): VarDef {
        let nameTok = expect(TokKind.Identifier, "identifier")
        let dims = ArrayList<Expr>()
        while (check(TokKind.LBracket)) {
            bump()
            dims.add(parseExp())
            expect(TokKind.RBracket, "]")
        }
        var initValue: Option<InitValue> = None
        if (accept(TokKind.Assign)) {
            if (isConst) {
                initValue = Some(parseConstInitVal())
            } else {
                initValue = Some(parseInitVal())
            }
        } else if (isConst) {
            fail("const variable '${nameTok.text}' must be initialized")
        }
        return VarDef(nameTok.text, dims, initValue, nameTok.pos)
    }

    private func parseInitVal(): InitValue {
        if (check(TokKind.LBrace)) {
            let start = pos()
            bump()
            let items = ArrayList<InitValue>()
            if (!check(TokKind.RBrace)) {
                items.add(parseInitVal())
                while (accept(TokKind.Comma)) {
                    if (check(TokKind.RBrace)) {
                        break
                    }
                    items.add(parseInitVal())
                }
            }
            expect(TokKind.RBrace, "}")
            return ListInit(items, start)
        }
        return ExprInit(parseExp())
    }

    // 常量初始化与普通初始化在语法上相同；常量性在语义分析阶段检查
    private func parseConstInitVal(): InitValue {
        return parseInitVal()
    }

    // ---------------- 函数定义 ----------------

    private func parseFuncDef(): FuncDef {
        let start = pos()
        var retType: BaseType
        if (accept(TokKind.KwVoid)) {
            retType = BaseType.Void
        } else if (accept(TokKind.KwInt)) {
            retType = BaseType.Int
        } else if (accept(TokKind.KwFloat)) {
            retType = BaseType.Float
        } else {
            fail("expected function return type, found ${cur().describe()}")
            retType = BaseType.Int
        }
        let nameTok = expect(TokKind.Identifier, "identifier")
        expect(TokKind.LParen, "(")
        let params = ArrayList<Param>()
        if (!check(TokKind.RParen)) {
            params.add(parseParam())
            while (accept(TokKind.Comma)) {
                params.add(parseParam())
            }
        }
        expect(TokKind.RParen, ")")
        let body = parseBlock()
        return FuncDef(retType, nameTok.text, params, body, start)
    }

    private func parseParam(): Param {
        let start = pos()
        let base = parseBType()
        let nameTok = expect(TokKind.Identifier, "identifier")
        let dimExprs = ArrayList<Expr>()
        var isArray = false
        if (accept(TokKind.LBracket)) {
            isArray = true
            expect(TokKind.RBracket, "]")
            while (accept(TokKind.LBracket)) {
                dimExprs.add(parseExp())
                expect(TokKind.RBracket, "]")
            }
        }
        return Param(Type.scalar(base), nameTok.text, dimExprs, isArray, start)
    }

    // 形参中的维度在语义分析阶段求值（需常量表），此处只做语法解析。

    // ---------------- 语句 ----------------

    private func parseBlock(): BlockStmt {
        let start = expect(TokKind.LBrace, "{")
        let items = ArrayList<BlockItem>()
        while (!check(TokKind.RBrace) && !check(TokKind.Eof)) {
            try {
                if (isDeclStart()) {
                    items.add(DeclItem(VarDeclNode(parseDecl())))
                } else {
                    items.add(StmtItem(parseStmt()))
                }
            } catch (e: ParseAbort) {
                synchronize()
            }
        }
        expect(TokKind.RBrace, "}")
        return BlockStmt(items, start.pos)
    }

    private func parseStmt(): Stmt {
        let start = pos()
        if (check(TokKind.LBrace)) {
            return parseBlock()
        }
        if (accept(TokKind.KwIf)) {
            expect(TokKind.LParen, "(")
            let cond = parseCond()
            expect(TokKind.RParen, ")")
            let thenBranch = parseStmt()
            var elseBranch: Option<Stmt> = None
            if (accept(TokKind.KwElse)) {
                elseBranch = Some(parseStmt())
            }
            return IfStmt(cond, thenBranch, elseBranch, start)
        }
        if (accept(TokKind.KwWhile)) {
            expect(TokKind.LParen, "(")
            let cond = parseCond()
            expect(TokKind.RParen, ")")
            let body = parseStmt()
            return WhileStmt(cond, body, start)
        }
        if (accept(TokKind.KwBreak)) {
            expect(TokKind.Semicolon, ";")
            return BreakStmt(start)
        }
        if (accept(TokKind.KwContinue)) {
            expect(TokKind.Semicolon, ";")
            return ContinueStmt(start)
        }
        if (accept(TokKind.KwReturn)) {
            var value: Option<Expr> = None
            if (!check(TokKind.Semicolon)) {
                value = Some(parseExp())
            }
            expect(TokKind.Semicolon, ";")
            return ReturnStmt(value, start)
        }
        if (accept(TokKind.Semicolon)) {
            return EmptyStmt(start)
        }
        // 表达式或赋值语句
        let e = parseExp()
        if (accept(TokKind.Assign)) {
            match (e) {
                case lv: LValExpr =>
                    let value = parseExp()
                    expect(TokKind.Semicolon, ";")
                    return AssignStmt(lv, value, start)
                case _ =>
                    fail("left side of assignment must be an lvalue")
                    return EmptyStmt(start)
            }
        }
        expect(TokKind.Semicolon, ";")
        return ExprStmt(e)
    }

    // ---------------- 表达式 ----------------

    // Exp ::= AddExp（关系运算、逻辑运算只允许出现在 Cond 中）
    public func parseExp(): Expr {
        return parseAdd()
    }

    // Cond ::= LOrExp
    private func parseCond(): Expr {
        return parseLOr()
    }

    private func parseLOr(): Expr {
        var left = parseLAnd()
        while (check(TokKind.Or)) {
            let p = pos()
            bump()
            let right = parseLAnd()
            left = BinaryExpr(BinOp.LogOr, left, right, p)
        }
        return left
    }

    private func parseLAnd(): Expr {
        var left = parseEq()
        while (check(TokKind.And)) {
            let p = pos()
            bump()
            let right = parseEq()
            left = BinaryExpr(BinOp.LogAnd, left, right, p)
        }
        return left
    }

    private func parseEq(): Expr {
        var left = parseRel()
        while (check(TokKind.Eq) || check(TokKind.Neq)) {
            let k = kind()
            let p = pos()
            bump()
            let right = parseRel()
            let op = if (k == TokKind.Eq) { BinOp.Eq } else { BinOp.Ne }
            left = BinaryExpr(op, left, right, p)
        }
        return left
    }

    private func parseRel(): Expr {
        var left = parseAdd()
        while (check(TokKind.Lt) || check(TokKind.Gt) || check(TokKind.Le) || check(TokKind.Ge)) {
            let k = kind()
            let p = pos()
            bump()
            let right = parseAdd()
            let op = match (k) {
                case TokKind.Lt => BinOp.Lt
                case TokKind.Gt => BinOp.Gt
                case TokKind.Le => BinOp.Le
                case _ => BinOp.Ge
            }
            left = BinaryExpr(op, left, right, p)
        }
        return left
    }

    private func parseAdd(): Expr {
        var left = parseMul()
        while (check(TokKind.Plus) || check(TokKind.Minus)) {
            let k = kind()
            let p = pos()
            bump()
            let right = parseMul()
            let op = if (k == TokKind.Plus) { BinOp.Add } else { BinOp.Sub }
            left = BinaryExpr(op, left, right, p)
        }
        return left
    }

    private func parseMul(): Expr {
        var left = parseUnary()
        while (check(TokKind.Star) || check(TokKind.Slash) || check(TokKind.Percent)) {
            let k = kind()
            let p = pos()
            bump()
            let right = parseUnary()
            let op = match (k) {
                case TokKind.Star => BinOp.Mul
                case TokKind.Slash => BinOp.Div
                case _ => BinOp.Mod
            }
            left = BinaryExpr(op, left, right, p)
        }
        return left
    }

    private func parseUnary(): Expr {
        let start = pos()
        if (accept(TokKind.Plus)) {
            return UnaryExpr(UnaryOp.Plus, parseUnary(), start)
        }
        if (accept(TokKind.Minus)) {
            return UnaryExpr(UnaryOp.Neg, parseUnary(), start)
        }
        if (accept(TokKind.Not)) {
            return UnaryExpr(UnaryOp.Not, parseUnary(), start)
        }
        return parsePrimary()
    }

    private func parsePrimary(): Expr {
        let start = pos()
        if (accept(TokKind.LParen)) {
            let e = parseExp()
            expect(TokKind.RParen, ")")
            return e
        }
        if (check(TokKind.IntLiteral)) {
            let t = bump()
            return IntLit(t.intValue, t.pos)
        }
        if (check(TokKind.FloatLiteral)) {
            let t = bump()
            return FloatLit(t.floatValue, t.text, t.pos)
        }
        if (check(TokKind.Identifier)) {
            let nameTok = bump()
            if (check(TokKind.LParen)) {
                bump()
                let args = ArrayList<Expr>()
                if (!check(TokKind.RParen)) {
                    args.add(parseExp())
                    while (accept(TokKind.Comma)) {
                        args.add(parseExp())
                    }
                }
                expect(TokKind.RParen, ")")
                return CallExpr(nameTok.text, args, nameTok.pos)
            }
            let indices = ArrayList<Expr>()
            while (check(TokKind.LBracket)) {
                bump()
                indices.add(parseExp())
                expect(TokKind.RBracket, "]")
            }
            return LValExpr(nameTok.text, indices, nameTok.pos)
        }
        fail("expected expression, found ${cur().describe()}")
        return IntLit(0, start)
    }
}

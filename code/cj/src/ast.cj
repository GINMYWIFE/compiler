package sysyc

import std.deriving.*

import std.collection.*

/*
 * 抽象语法树（AST）。采用面向对象继承结构：
 * 表达式 Expr、语句 Stmt 为抽象基类，各具体节点继承之；
 * 顶层 CompUnit 由全局变量声明与函数定义组成。
 * 每个节点保留源位置，并提供 dump() 用于 --ast 打印。
 */

@Derive[Equatable]
public enum BaseType {
    | Int
    | Float
    | Void
}

/*
 * 类型：基础类型 + 数组维度。
 * dims 为空表示标量；对于数组，dims 保存各维大小，
 * 其中函数形参的首维用 -1 表示“未知长度”（即指针）。
 */
public class Type {
    public let base: BaseType
    public let dims: ArrayList<Int64>

    public init(base: BaseType, dims: ArrayList<Int64>) {
        this.base = base
        this.dims = dims
    }

    public static func scalar(base: BaseType): Type {
        return Type(base, ArrayList<Int64>())
    }

    public static func array(base: BaseType, dims: ArrayList<Int64>): Type {
        return Type(base, dims)
    }

    public func isVoid(): Bool {
        return base == BaseType.Void
    }

    public func isScalar(): Bool {
        return dims.size == 0 || dims.size == 1
    }

    public func isArray(): Bool {
        return dims.size > 0
    }

    public func rank(): Int64 {
        return dims.size
    }

    public func toString(): String {
        let sb = StringBuilder()
        sb.append(match (base) {
            case BaseType.Int => "int"
            case BaseType.Float => "float"
            case BaseType.Void => "void"
        })
        for (d in dims) {
            sb.append("[${d}]")
        }
        return sb.toString()
    }

    public func sameAs(other: Type): Bool {
        if (base != other.base || dims.size != other.dims.size) {
            return false
        }
        var i: Int64 = 0
        while (i < dims.size) {
            if (dims[i] != other.dims[i]) {
                return false
            }
            i = i + 1
        }
        return true
    }
}

// ---------------- 表达式 ----------------

public abstract class Expr {
    public let pos: Pos
    // 语义分析后填入的静态类型（IR 生成阶段读取）
    public var semType: TypeInfo = TypeInfo.ScalarI
    public init(pos: Pos) {
        this.pos = pos
    }
    public func dump(indent: String): String
}

public class IntLit <: Expr {
    public let value: Int64
    public init(value: Int64, pos: Pos) {
        super(pos)
        this.value = value
    }
    public func dump(indent: String): String {
        return "${indent}IntLit(${value})"
    }
}

public class FloatLit <: Expr {
    public let value: Float64
    public let text: String
    public init(value: Float64, text: String, pos: Pos) {
        super(pos)
        this.value = value
        this.text = text
    }
    public func dump(indent: String): String {
        return "${indent}FloatLit(${text})"
    }
}

public class LValExpr <: Expr {
    public let name: String
    public let indices: ArrayList<Expr>
    public init(name: String, indices: ArrayList<Expr>, pos: Pos) {
        super(pos)
        this.name = name
        this.indices = indices
    }
    public func dump(indent: String): String {
        let sb = StringBuilder()
        sb.append("${indent}LVal(${name}")
        for (e in indices) {
            sb.append("[\n")
            sb.append(e.dump(indent + "  "))
            sb.append("]")
        }
        sb.append(")")
        return sb.toString()
    }
}

public class CallExpr <: Expr {
    public let name: String
    public let args: ArrayList<Expr>
    public init(name: String, args: ArrayList<Expr>, pos: Pos) {
        super(pos)
        this.name = name
        this.args = args
    }
    public func dump(indent: String): String {
        let sb = StringBuilder()
        sb.append("${indent}Call(${name})\n")
        for (a in args) {
            sb.append(a.dump(indent + "  "))
            sb.append("\n")
        }
        return sb.toString().trimAsciiEnd()
    }
}

@Derive[Equatable]
public enum UnaryOp {
    | Plus
    | Neg
    | Not
}

public class UnaryExpr <: Expr {
    public let op: UnaryOp
    public let operand: Expr
    public init(op: UnaryOp, operand: Expr, pos: Pos) {
        super(pos)
        this.op = op
        this.operand = operand
    }
    public func dump(indent: String): String {
        let name = match (op) {
            case UnaryOp.Plus => "+"
            case UnaryOp.Neg => "-"
            case UnaryOp.Not => "!"
        }
        return "${indent}Unary(${name})\n${operand.dump(indent + "  ")}"
    }
}

@Derive[Equatable]
public enum BinOp {
    | Add
    | Sub
    | Mul
    | Div
    | Mod
    | Lt
    | Gt
    | Le
    | Ge
    | Eq
    | Ne
    | LogAnd
    | LogOr
}

public class BinaryExpr <: Expr {
    public let op: BinOp
    public let lhs: Expr
    public let rhs: Expr
    public init(op: BinOp, lhs: Expr, rhs: Expr, pos: Pos) {
        super(pos)
        this.op = op
        this.lhs = lhs
        this.rhs = rhs
    }
    public func dump(indent: String): String {
        let name = match (op) {
            case BinOp.Add => "+"
            case BinOp.Sub => "-"
            case BinOp.Mul => "*"
            case BinOp.Div => "/"
            case BinOp.Mod => "%"
            case BinOp.Lt => "<"
            case BinOp.Gt => ">"
            case BinOp.Le => "<="
            case BinOp.Ge => ">="
            case BinOp.Eq => "=="
            case BinOp.Ne => "!="
            case BinOp.LogAnd => "&&"
            case BinOp.LogOr => "||"
        }
        return "${indent}Binary(${name})\n${lhs.dump(indent + "  ")}\n${rhs.dump(indent + "  ")}"
    }
}

// ---------------- 初始化值 ----------------

public abstract class InitValue {
    public let pos: Pos
    public init(pos: Pos) {
        this.pos = pos
    }
    public func dump(indent: String): String
}

public class ExprInit <: InitValue {
    public let expr: Expr
    public init(expr: Expr) {
        super(expr.pos)
        this.expr = expr
    }
    public func dump(indent: String): String {
        return expr.dump(indent)
    }
}

public class ListInit <: InitValue {
    public let items: ArrayList<InitValue>
    public init(items: ArrayList<InitValue>, pos: Pos) {
        super(pos)
        this.items = items
    }
    public func dump(indent: String): String {
        let sb = StringBuilder()
        sb.append("${indent}InitList")
        if (items.size > 0) {
            sb.append("\n")
            var first = true
            for (it in items) {
                if (!first) {
                    sb.append("\n")
                }
                sb.append(it.dump(indent + "  "))
                first = false
            }
        }
        return sb.toString()
    }
}

// ---------------- 声明与语句 ----------------

public class VarDef {
    public let name: String
    public let dimExprs: ArrayList<Expr>
    public let initValue: Option<InitValue>
    public let pos: Pos
    public init(name: String, dimExprs: ArrayList<Expr>, initValue: Option<InitValue>, pos: Pos) {
        this.name = name
        this.dimExprs = dimExprs
        this.initValue = initValue
        this.pos = pos
    }
}

public class VarDecl {
    public let isConst: Bool
    public let base: BaseType
    public let defs: ArrayList<VarDef>
    public let pos: Pos
    public init(isConst: Bool, base: BaseType, defs: ArrayList<VarDef>, pos: Pos) {
        this.isConst = isConst
        this.base = base
        this.defs = defs
        this.pos = pos
    }
}

public abstract class Decl {
    public let pos: Pos
    public init(pos: Pos) {
        this.pos = pos
    }
    public func dump(indent: String): String
}

public class VarDeclNode <: Decl {
    public let decl: VarDecl
    public init(decl: VarDecl) {
        super(decl.pos)
        this.decl = decl
    }
    public func dump(indent: String): String {
        let sb = StringBuilder()
        let tag = if (decl.isConst) { "ConstDecl" } else { "VarDecl" }
        sb.append("${indent}${tag}(${baseTypeName(decl.base)})")
        for (d in decl.defs) {
            sb.append("\n${indent}  Def(${d.name})")
            for (e in d.dimExprs) {
                sb.append("\n${indent}    dim:\n")
                sb.append(e.dump(indent + "      "))
            }
            match (d.initValue) {
                case Some(v) =>
                    sb.append("\n${indent}    init:\n")
                    sb.append(v.dump(indent + "      "))
                case None => ()
            }
        }
        return sb.toString()
    }
}

public class Param {
    public let ty: Type
    public let name: String
    public let dimExprs: ArrayList<Expr>
    public let isArray: Bool
    public let pos: Pos
    public init(ty: Type, name: String, dimExprs: ArrayList<Expr>, isArray: Bool, pos: Pos) {
        this.ty = ty
        this.name = name
        this.dimExprs = dimExprs
        this.isArray = isArray
        this.pos = pos
    }
}

public class FuncDef <: Decl {
    public let retType: BaseType
    public let name: String
    public let params: ArrayList<Param>
    public let body: BlockStmt
    public init(retType: BaseType, name: String, params: ArrayList<Param>, body: BlockStmt, pos: Pos) {
        super(pos)
        this.retType = retType
        this.name = name
        this.params = params
        this.body = body
    }
    public func dump(indent: String): String {
        let sb = StringBuilder()
        sb.append("${indent}FuncDef(${name}) -> ${baseTypeName(retType)}")
        if (params.size > 0) {
            sb.append("\n${indent}  Params")
            for (p in params) {
                sb.append("\n${indent}    Param(${p.name}: ${p.ty.toString()})")
            }
        }
        sb.append("\n")
        sb.append(body.dump(indent + "  "))
        return sb.toString()
    }
}

public abstract class Stmt {
    public let pos: Pos
    public init(pos: Pos) {
        this.pos = pos
    }
    public func dump(indent: String): String
}

public class BlockStmt <: Stmt {
    public let items: ArrayList<BlockItem>
    public init(items: ArrayList<BlockItem>, pos: Pos) {
        super(pos)
        this.items = items
    }
    public func dump(indent: String): String {
        let sb = StringBuilder()
        sb.append("${indent}Block")
        for (it in items) {
            sb.append("\n")
            sb.append(it.dump(indent + "  "))
        }
        return sb.toString()
    }
}

// 块内元素：声明或语句
public abstract class BlockItem {
    public let pos: Pos
    public init(pos: Pos) {
        this.pos = pos
    }
    public func dump(indent: String): String
}

public class DeclItem <: BlockItem {
    public let decl: Decl
    public init(decl: Decl) {
        super(decl.pos)
        this.decl = decl
    }
    public func dump(indent: String): String {
        return decl.dump(indent)
    }
}

public class StmtItem <: BlockItem {
    public let stmt: Stmt
    public init(stmt: Stmt) {
        super(stmt.pos)
        this.stmt = stmt
    }
    public func dump(indent: String): String {
        return stmt.dump(indent)
    }
}

public class EmptyStmt <: Stmt {
    public init(pos: Pos) {
        super(pos)
    }
    public func dump(indent: String): String {
        return "${indent}Empty"
    }
}

public class ExprStmt <: Stmt {
    public let expr: Expr
    public init(expr: Expr) {
        super(expr.pos)
        this.expr = expr
    }
    public func dump(indent: String): String {
        return "${indent}ExprStmt\n${expr.dump(indent + "  ")}"
    }
}

public class AssignStmt <: Stmt {
    public let target: LValExpr
    public let value: Expr
    public init(target: LValExpr, value: Expr, pos: Pos) {
        super(pos)
        this.target = target
        this.value = value
    }
    public func dump(indent: String): String {
        return "${indent}Assign\n${target.dump(indent + "  ")}\n${value.dump(indent + "  ")}"
    }
}

public class IfStmt <: Stmt {
    public let cond: Expr
    public let thenBranch: Stmt
    public let elseBranch: Option<Stmt>
    public init(cond: Expr, thenBranch: Stmt, elseBranch: Option<Stmt>, pos: Pos) {
        super(pos)
        this.cond = cond
        this.thenBranch = thenBranch
        this.elseBranch = elseBranch
    }
    public func dump(indent: String): String {
        let sb = StringBuilder()
        sb.append("${indent}If\n${cond.dump(indent + "  ")}\n${indent}  Then\n${thenBranch.dump(indent + "    ")}")
        match (elseBranch) {
            case Some(s) =>
                sb.append("\n${indent}  Else\n${s.dump(indent + "    ")}")
            case None => ()
        }
        return sb.toString()
    }
}

public class WhileStmt <: Stmt {
    public let cond: Expr
    public let body: Stmt
    public init(cond: Expr, body: Stmt, pos: Pos) {
        super(pos)
        this.cond = cond
        this.body = body
    }
    public func dump(indent: String): String {
        return "${indent}While\n${cond.dump(indent + "  ")}\n${body.dump(indent + "  ")}"
    }
}

public class BreakStmt <: Stmt {
    public init(pos: Pos) {
        super(pos)
    }
    public func dump(indent: String): String {
        return "${indent}Break"
    }
}

public class ContinueStmt <: Stmt {
    public init(pos: Pos) {
        super(pos)
    }
    public func dump(indent: String): String {
        return "${indent}Continue"
    }
}

public class ReturnStmt <: Stmt {
    public let value: Option<Expr>
    public init(value: Option<Expr>, pos: Pos) {
        super(pos)
        this.value = value
    }
    public func dump(indent: String): String {
        let sb = StringBuilder()
        sb.append("${indent}Return")
        match (value) {
            case Some(e) =>
                sb.append("\n")
                sb.append(e.dump(indent + "  "))
            case None => ()
        }
        return sb.toString()
    }
}

public class CompUnit {
    public let items: ArrayList<Decl>
    public init(items: ArrayList<Decl>) {
        this.items = items
    }
    public func dump(): String {
        let sb = StringBuilder()
        sb.append("CompUnit")
        for (d in items) {
            sb.append("\n")
            sb.append(d.dump("  "))
        }
        return sb.toString()
    }
}

public func baseTypeName(b: BaseType): String {
    return match (b) {
        case BaseType.Int => "int"
        case BaseType.Float => "float"
        case BaseType.Void => "void"
    }
}




package sysyc

import std.collection.*

/*
 * 常量表达式的求值。
 *
 * 用于：数组维度、const 变量初始化、全局变量初始化等必须为编译期常量的场合。
 * 采用与 C 语言相近的语义：
 *  - 整数运算按 64 位有符号整数计算，最后按 int(32 位) 截断；
 *  - 浮点运算使用双精度；
 *  - 只在两边均为整数时做整数除法/取模，否则按浮点处理。
 *
 * 返回 Option：当表达式不是编译期常量（含函数调用、非 const 变量等）时返回 None。
 */

public enum ConstVal {
    | IntVal(Int64)
    | FloatVal(Float64)
}

public class ConstEval {
    // 常量环境：作用域栈，每层为 名称 -> 值
    private let scopes: ArrayList<HashMap<String, ConstVal>>

    public init() {
        this.scopes = ArrayList<HashMap<String, ConstVal>>()
        this.scopes.add(HashMap<String, ConstVal>())
    }

    public static func empty(): ConstEval {
        return ConstEval()
    }

    public func pushScope(): Unit {
        scopes.add(HashMap<String, ConstVal>())
    }

    public func popScope(): Unit {
        if (scopes.size > 1) {
            scopes.remove(at: scopes.size - 1)
        }
    }

    public func bind(name: String, value: ConstVal): Unit {
        scopes[scopes.size - 1][name] = value
    }

    public func lookup(name: String): Option<ConstVal> {
        var i = scopes.size - 1
        while (i >= 0) {
            let found = scopes[i].get(name)
            match (found) {
                case Some(v) => return Some(v)
                case None => ()
            }
            i = i - 1
        }
        return None
    }

    public func eval(e: Expr): Option<ConstVal> {
        match (e) {
            case l: IntLit => return Some(ConstVal.IntVal(l.value))
            case f: FloatLit => return Some(ConstVal.FloatVal(f.value))
            case u: UnaryExpr => return evalUnary(u)
            case b: BinaryExpr => return evalBinary(b)
            case p: LValExpr =>
                if (p.indices.size != 0) {
                    return None
                }
                return lookup(p.name)
            case _ => return None
        }
    }

    private func evalUnary(u: UnaryExpr): Option<ConstVal> {
        let v = eval(u.operand)
        match (v) {
            case Some(ConstVal.IntVal(i)) =>
                let r = match (u.op) {
                    case UnaryOp.Plus => i
                    case UnaryOp.Neg => truncI32(-i)
                    case UnaryOp.Not => if (i == 0) { 1 } else { 0 }
                }
                return Some(ConstVal.IntVal(r))
            case Some(ConstVal.FloatVal(f)) =>
                return match (u.op) {
                    case UnaryOp.Plus => Some(ConstVal.FloatVal(f))
                    case UnaryOp.Neg => Some(ConstVal.FloatVal(-f))
                    case UnaryOp.Not => Some(ConstVal.IntVal(if (f == 0.0) { 1 } else { 0 }))
                }
            case None => return None
        }
    }

    private func evalBinary(b: BinaryExpr): Option<ConstVal> {
        let l = eval(b.lhs)
        let r = eval(b.rhs)
        match ((l, r)) {
            case (Some(ConstVal.IntVal(x)), Some(ConstVal.IntVal(y))) =>
                return Some(ConstVal.IntVal(evalIntBin(b.op, x, y)))
            case (Some(a), Some(c)) =>
                return Some(ConstVal.FloatVal(evalFloatBin(b.op, toFloat(a), toFloat(c))))
            case _ => return None
        }
    }

    private func toFloat(v: ConstVal): Float64 {
        return match (v) {
            case ConstVal.IntVal(i) => Float64(i)
            case ConstVal.FloatVal(f) => f
        }
    }

    private func evalIntBin(op: BinOp, x: Int64, y: Int64): Int64 {
        return match (op) {
            case BinOp.Add => truncI32(x + y)
            case BinOp.Sub => truncI32(x - y)
            case BinOp.Mul => truncI32(x * y)
            case BinOp.Div => if (y == 0) { 0 } else { truncI32(x / y) }
            case BinOp.Mod => if (y == 0) { 0 } else { truncI32(x % y) }
            case BinOp.Lt => if (x < y) { 1 } else { 0 }
            case BinOp.Gt => if (x > y) { 1 } else { 0 }
            case BinOp.Le => if (x <= y) { 1 } else { 0 }
            case BinOp.Ge => if (x >= y) { 1 } else { 0 }
            case BinOp.Eq => if (x == y) { 1 } else { 0 }
            case BinOp.Ne => if (x != y) { 1 } else { 0 }
            case BinOp.LogAnd => if (x != 0 && y != 0) { 1 } else { 0 }
            case BinOp.LogOr => if (x != 0 || y != 0) { 1 } else { 0 }
        }
    }

    private func evalFloatBin(op: BinOp, x: Float64, y: Float64): Float64 {
        return match (op) {
            case BinOp.Add => x + y
            case BinOp.Sub => x - y
            case BinOp.Mul => x * y
            case BinOp.Div => x / y
            case BinOp.Mod => 0.0
            case BinOp.Lt => if (x < y) { 1.0 } else { 0.0 }
            case BinOp.Gt => if (x > y) { 1.0 } else { 0.0 }
            case BinOp.Le => if (x <= y) { 1.0 } else { 0.0 }
            case BinOp.Ge => if (x >= y) { 1.0 } else { 0.0 }
            case BinOp.Eq => if (x == y) { 1.0 } else { 0.0 }
            case BinOp.Ne => if (x != y) { 1.0 } else { 0.0 }
            case BinOp.LogAnd => if (x != 0.0 && y != 0.0) { 1.0 } else { 0.0 }
            case BinOp.LogOr => if (x != 0.0 || y != 0.0) { 1.0 } else { 0.0 }
        }
    }
}

// 把 64 位中间结果截断为 32 位有符号整数，再扩展回 64 位（模拟 C 的 int 语义）。
public func truncI32(v: Int64): Int64 {
    let masked = v & 0xFFFFFFFF
    let low: Int32 = Int32(masked)
    return Int64(low)
}

package sysyc

import std.collection.*
import std.deriving.*

/*
 * 中间表示：三地址码（TAC，Three-Address Code）。
 *
 * 设计说明：
 *  - 操作数 Operand 取值为：临时变量 Temp、具名变量 Var、整数常量、浮点常量。
 *  - 指令 Instr 覆盖算术/逻辑运算、赋值、取址、数组元素读写、
 *    无条件/条件跳转、有参与无参调用、返回。
 *  - 基本块 BasicBlock 以标号开头、以跳转或返回结尾；
 *    过程 Proc 表示一个函数（或 main），包含基本块与参数信息。
 *  - 数组元素统一用“基址 + 字节偏移”的地址形式表示：先计算地址，
 *    再用 Load/Store 读写，便于后端与优化统一处理。
 */

public abstract class Operand {
    public func render(): String
}

//临时变量
public class Temp <: Operand {
    public let id: Int64
    public init(id: Int64) {
        this.id = id
    }
    //操作数转换成字符串
    public func render(): String {
        return "t${id}"
    }
}

//普通变量
public class Var <: Operand {
    public let name: String
    public init(name: String) {
        this.name = name
    }
    public func render(): String {
        return name
    }
}

//整数常量
public class IntConst <: Operand {
    public let value: Int64
    public init(value: Int64) {
        this.value = value
    }
    public func render(): String {
        return "${value}"
    }
}

//浮点常量
public class FloatConst <: Operand {
    public let value: Float64
    public let text: String
    public init(value: Float64, text: String) {
        this.value = value
        this.text = text
    }
    public func render(): String {
        return text
    }
}

//运算符定义
@Derive[Equatable]
public enum TacOp {
    | Add
    | Sub
    | Mul
    | Div
    | Mod
    | FAdd
    | FSub
    | FMul
    | FDiv
    | Lt
    | Gt
    | Le
    | Ge
    | Eq
    | Ne
    | FLt
    | FGt
    | FLe
    | FGe
    | FEq
    | FNe
    | Neg
    | FNeg
    | Not
    | IToF
    | FToI
}

//将枚举运算符转换成字符串，例如 Add 转换成 add
public func tacOpName(op: TacOp): String {
    return match (op) {
        case TacOp.Add => "add"
        case TacOp.Sub => "sub"
        case TacOp.Mul => "mul"
        case TacOp.Div => "div"
        case TacOp.Mod => "mod"
        case TacOp.FAdd => "fadd"
        case TacOp.FSub => "fsub"
        case TacOp.FMul => "fmul"
        case TacOp.FDiv => "fdiv"
        case TacOp.Lt => "lt"
        case TacOp.Gt => "gt"
        case TacOp.Le => "le"
        case TacOp.Ge => "ge"
        case TacOp.Eq => "eq"
        case TacOp.Ne => "ne"
        case TacOp.FLt => "flt"
        case TacOp.FGt => "fgt"
        case TacOp.FLe => "fle"
        case TacOp.FGe => "fge"
        case TacOp.FEq => "feq"
        case TacOp.FNe => "fne"
        case TacOp.Neg => "neg"
        case TacOp.FNeg => "fneg"
        case TacOp.Not => "not"
        case TacOp.IToF => "itof"
        case TacOp.FToI => "ftoi"
    }
}

//Instr 是所有中间代码指令的抽象父类，不同的指令通过继承 Instr 实现
public abstract class Instr {
    public func render(): String
}

// dst = op a b 二元运算
public class BinInstr <: Instr {
    public let op: TacOp
    public let dst: Operand
    public let a: Operand
    public let b: Operand
    public init(op: TacOp, dst: Operand, a: Operand, b: Operand) {
        this.op = op
        this.dst = dst
        this.a = a
        this.b = b
    }
    public func render(): String {
        return "${dst.render()} = ${tacOpName(op)} ${a.render()}, ${b.render()}"
    }
}

// dst = op a 一元运算
public class UnInstr <: Instr {
    public let op: TacOp
    public let dst: Operand
    public let a: Operand
    public init(op: TacOp, dst: Operand, a: Operand) {
        this.op = op
        this.dst = dst
        this.a = a
    }
    public func render(): String {
        return "${dst.render()} = ${tacOpName(op)} ${a.render()}"
    }
}

// dst = src 赋值 a = b
public class CopyInstr <: Instr {
    public let dst: Operand
    public let src: Operand
    public init(dst: Operand, src: Operand) {
        this.dst = dst
        this.src = src
    }
    public func render(): String {
        return "${dst.render()} = ${src.render()}"
    }
}

// dst = &src  获取变量地址 t1 = addr a
public class AddrOfInstr <: Instr {
    public let dst: Operand
    public let src: Operand
    public init(dst: Operand, src: Operand) {
        this.dst = dst
        this.src = src
    }
    public func render(): String {
        return "${dst.render()} = addr ${src.render()}"
    }
}

// dst = *src  （按地址读取）t2 = load t1
public class LoadInstr <: Instr {
    public let dst: Operand
    public let src: Operand
    public init(dst: Operand, src: Operand) {
        this.dst = dst
        this.src = src
    }
    public func render(): String {
        return "${dst.render()} = load ${src.render()}"
    }
}

// *dst = src  （按地址写入）store 10, t1
public class StoreInstr <: Instr {
    public let dst: Operand
    public let src: Operand
    public init(dst: Operand, src: Operand) {
        this.dst = dst
        this.src = src
    }
    public func render(): String {
        return "store ${src.render()}, ${dst.render()}"
    }
}

// 跳转指令
//无条件跳转
public class GotoInstr <: Instr {
    public let label: Int64
    public init(label: Int64) {
        this.label = label
    }
    public func render(): String {
        return "goto L${label}"
    }
}

// if cond == 0 goto label   （cond 为 0 时跳转）
public class BranchZeroInstr <: Instr {
    public let cond: Operand
    public let label: Int64
    public init(cond: Operand, label: Int64) {
        this.cond = cond
        this.label = label
    }
    public func render(): String {
        return "if ${cond.render()} == 0 goto L${label}"
    }
}

// if cond != 0 goto label   （cond 不为 0 时跳转）
public class BranchNonZeroInstr <: Instr {
    public let cond: Operand
    public let label: Int64
    public init(cond: Operand, label: Int64) {
        this.cond = cond
        this.label = label
    }
    public func render(): String {
        return "if ${cond.render()} != 0 goto L${label}"
    }
}

// 为数组分配指定字节数的空间
public class AllocInstr <: Instr {
    public let dst: Operand
    public let size: Int64
    public init(dst: Operand, size: Int64) {
        this.dst = dst
        this.size = size
    }
    public func render(): String {
        return "alloc ${dst.render()}, ${size}"
    }
}

// 把从 dst 起 size 字节清零
public class ZeroInstr <: Instr {
    public let dst: Operand
    public let size: Int64
    public init(dst: Operand, size: Int64) {
        this.dst = dst
        this.size = size
    }
    public func render(): String {
        return "zero ${dst.render()}, ${size}"
    }
}

// param x   （为调用准备实参）
public class ParamInstr <: Instr {
    public let value: Operand
    public init(value: Operand) {
        this.value = value
    }
    public func render(): String {
        return "param ${value.render()}"
    }
}

// call f, n   （dst 可为 None，表示无返回值）执行函数调用
public class CallInstr <: Instr {
    public let dst: Option<Operand>
    public let callee: String
    public let argCount: Int64
    public init(dst: Option<Operand>, callee: String, argCount: Int64) {
        this.dst = dst
        this.callee = callee
        this.argCount = argCount
    }
    public func render(): String {
        let head = match (dst) {
            case Some(d) => "${d.render()} = "
            case None => ""
        }
        return "${head}call ${callee}, ${argCount}"
    }
}

// return x  /  return 函数返回
public class RetInstr <: Instr {
    public let value: Option<Operand>
    public init(value: Option<Operand>) {
        this.value = value
    }
    public func render(): String {
        return match (value) {
            case Some(v) => "return ${v.render()}"
            case None => "return"
        }
    }
}

// 伪指令：标号（在基本块头部统一输出，指令流内部不使用）
public class LabelInstr <: Instr {
    public let label: Int64
    public init(label: Int64) {
        this.label = label
    }
    public func render(): String {
        return "L${label}:"
    }
}

// 伪指令：注释
public class CommentInstr <: Instr {
    public let text: String
    public init(text: String) {
        this.text = text
    }
    public func render(): String {
        return "# ${text}"
    }
}

//基本块（只有一个入口、内部顺序执行的连续指令序列）
public class BasicBlock {
    public let label: Int64 //基本块标号
    public let instrs: ArrayList<Instr> //基本块内部的指令列表
    public init(label: Int64) {
        this.label = label
        this.instrs = ArrayList<Instr>()
    }
    public func terminated(): Bool {
        if (instrs.size == 0) {
            return false
        }
        //如果最后一条指令是跳转或者 return，基本块已经终止
        let last = instrs[instrs.size - 1]
        return last is GotoInstr || last is BranchZeroInstr || last is RetInstr
    }
}

//保存函数参数信息
public class ParamInfo {
    public let name: String
    public let ty: Type
    public let isArray: Bool
    public init(name: String, ty: Type, isArray: Bool) {
        this.name = name
        this.ty = ty
        this.isArray = isArray
    }
}

//函数过程
public class Proc {
    public let name: String
    public let retType: BaseType //返回类型
    public let params: ArrayList<ParamInfo> //参数列表
    public let blocks: ArrayList<BasicBlock> //基本快列表
    public init(name: String, retType: BaseType, params: ArrayList<ParamInfo>, blocks: ArrayList<BasicBlock>) {
        this.name = name
        this.retType = retType
        this.params = params
        this.blocks = blocks
    }
    //使用 StringBuilder 将函数信息、基本块标号和指令拼接起来->三地址码文本
    public func render(): String {
        let sb = StringBuilder()
        let retName = baseTypeName(retType)
        let names = ArrayList<String>()
        for (p in params) {
            names.add("${p.name}:${p.ty.toString()}")
        }
        sb.append("function ${name}(${String.join(names.toArray(), delimiter: ", ")}) -> ${retName}")
        sb.append("\n")
        for (b in blocks) {
            sb.append("L${b.label}:\n")
            for (i in b.instrs) {
                sb.append("  ")
                sb.append(i.render())
                sb.append("\n")
            }
        }
        sb.append("end")
        return sb.toString()
    }
}

//整个中间代码程序
public class TacProgram {
    public let procs: ArrayList<Proc> //所有函数过程
    public let globals: ArrayList<GlobalVar> //所有全局变量
    public init(procs: ArrayList<Proc>, globals: ArrayList<GlobalVar>) {
        this.procs = procs
        this.globals = globals
    }
    //把全局变量和所有函数的中间代码拼接起来
    public func render(): String {
        let sb = StringBuilder()
        for (g in globals) {
            sb.append(g.render())
            sb.append("\n")
        }
        var first = true
        for (p in procs) {
            if (!first) {
                sb.append("\n")
            }
            sb.append(p.render())
            sb.append("\n")
            first = false
        }
        return sb.toString()
    }
}

// 全局变量：类型、名称、维度、是否常量、初始化数据（整数/浮点以字符串保存）
public class GlobalVar {
    public let name: String
    public let base: BaseType
    public let dims: ArrayList<Int64>
    public let isConst: Bool
    public let initData: ArrayList<String>
    public init(name: String, base: BaseType, dims: ArrayList<Int64>, isConst: Bool, initData: ArrayList<String>) {
        this.name = name
        this.base = base
        this.dims = dims
        this.isConst = isConst
        this.initData = initData
    }
    //计算数组元素总数
    public func totalCount(): Int64 {
        var n: Int64 = 1
        for (d in dims) {
            n = n * d
        }
        return n
    }
    //将全局变量转换成中间代码文本
    public func render(): String {
        let sb = StringBuilder()
        sb.append("global ")
        sb.append(if (isConst) { "const " } else { "" })
        sb.append(baseTypeName(base))
        sb.append(" ${name}")
        for (d in dims) {
            sb.append("[${d}]")
        }
        if (initData.size > 0) {
            sb.append(" = {")
            sb.append(String.join(initData.toArray(), delimiter: ", "))
            sb.append("}")
        }
        return sb.toString()
    }
}

package sysyc

import std.collection.*

/*
 * 中间代码优化（在 TAC 上进行，见任务书 4.5）。
 *
 * 实现的优化 pass（可独立开关）：
 *  1. 常量折叠（constant folding）：编译期计算常量操作数上的算术与比较，
 *     例如 3 * 4 -> 12、x + 0 -> x。
 *  2. 常量传播（constant propagation）：把已知为常量的临时量/变量的值替换到使用处，
 *     例如 a = 3; b = a + 5  ->  b = 8。只在能确认 a 未被重定义时传播。
 *  3. 死代码删除（dead code elimination）：删除结果从未被使用、且没有副作用的指令。
 *  4. 窥孔优化（peephole）：t = a + 0 -> t = a；t = a * 1 -> t = a；
 *     t = a; goto L; L: -> 删除跳转到下一条指令的 goto。
 *
 * 安全性前提（报告中作为反例讨论）：
 *  - 不跨 call 传播：被调函数可能通过全局变量改写内存，也可能有 I/O 副作用；
 *  - 不删除有副作用的指令：call、store、param、return、跳转；
 *  - 浮点只做 0/1 的加乘恒等变换，避免破坏舍入、NaN 与有符号零的语义；
 *  - 整数除法/取模在除数为常量 0 时不折叠（运行时语义保留）。
 */

public class Optimizer {
    public init() {}

    // 依次运行全部优化，直到常量传播/折叠/窥孔不再发生变化，最后做死代码删除
    public func optimize(p: Proc): Proc {
        var blocks = p.blocks
        var round: Int64 = 0
        while (round < 8) {
            let before = countInstrs(blocks)
            blocks = constantPropagate(blocks)
            blocks = foldConstants(blocks)
            blocks = peephole(blocks)
            if (countInstrs(blocks) == before) {
                break
            }
            round = round + 1
        }
        blocks = deadCodeEliminate(blocks)
        return Proc(p.name, p.retType, p.params, blocks)
    }

    private func countInstrs(blocks: ArrayList<BasicBlock>): Int64 {
        var n: Int64 = 0
        for (b in blocks) {
            n = n + b.instrs.size
        }
        return n
    }

    // ---------------- 1. 常量折叠 ----------------
    public func foldConstants(blocks: ArrayList<BasicBlock>): ArrayList<BasicBlock> {
        for (b in blocks) {
            var i: Int64 = 0
            while (i < b.instrs.size) {
                match (b.instrs[i]) {
                    case bi: BinInstr =>
                        match (foldBin(bi.op, bi.a, bi.b)) {
                            case Some(v) => b.instrs[i] = CopyInstr(bi.dst, v)
                            case None => ()
                        }
                    case ui: UnInstr =>
                        match (foldUn(ui.op, ui.a)) {
                            case Some(v) => b.instrs[i] = CopyInstr(ui.dst, v)
                            case None => ()
                        }
                    case _ => ()
                }
                i = i + 1
            }
        }
        return blocks
    }

    private func foldBin(op: TacOp, a: Operand, b: Operand): Option<Operand> {
        match (a) {
            case x: IntConst =>
                match (b) {
                    case y: IntConst =>
                        let p = x.value
                        let q = y.value
                        return match (op) {
                            case TacOp.Add => Some(IntConst(toI32(p + q)))
                            case TacOp.Sub => Some(IntConst(toI32(p - q)))
                            case TacOp.Mul => Some(IntConst(toI32(p * q)))
                            case TacOp.Div => if (q == 0) { None } else { Some(IntConst(toI32(p / q))) }
                            case TacOp.Mod => if (q == 0) { None } else { Some(IntConst(toI32(p % q))) }
                            case TacOp.Lt => Some(IntConst(if (p < q) { 1 } else { 0 }))
                            case TacOp.Gt => Some(IntConst(if (p > q) { 1 } else { 0 }))
                            case TacOp.Le => Some(IntConst(if (p <= q) { 1 } else { 0 }))
                            case TacOp.Ge => Some(IntConst(if (p >= q) { 1 } else { 0 }))
                            case TacOp.Eq => Some(IntConst(if (p == q) { 1 } else { 0 }))
                            case TacOp.Ne => Some(IntConst(if (p != q) { 1 } else { 0 }))
                            case _ => None
                        }
                    case _ => ()
                }
            case _ => ()
        }
        match (a) {
            case x: FloatConst =>
                match (b) {
                    case y: FloatConst =>
                        let p = x.value
                        let q = y.value
                        let r: Option<Float64> = match (op) {
                            case TacOp.FAdd => Some(toF32(p + q))
                            case TacOp.FSub => Some(toF32(p - q))
                            case TacOp.FMul => Some(toF32(p * q))
                            case TacOp.FDiv => if (q == 0.0) { None } else { Some(toF32(p / q)) }
                            case _ => None
                        }
                        return match (r) {
                            case Some(v) => Some(FloatConst(v, floatText(v)))
                            case None => None
                        }
                    case _ => ()
                }
            case _ => ()
        }
        return None
    }

    private func foldUn(op: TacOp, a: Operand): Option<Operand> {
        match (a) {
            case x: IntConst =>
                return match (op) {
                    case TacOp.Neg => Some(IntConst(toI32(-x.value)))
                    case TacOp.Not => Some(IntConst(if (x.value == 0) { 1 } else { 0 }))
                    case TacOp.IToF => Some(FloatConst(toF32(Float64(x.value)), floatText(toF32(Float64(x.value)))))
                    case _ => None
                }
            case y: FloatConst =>
                return match (op) {
                    case TacOp.FNeg => Some(FloatConst(-y.value, floatText(-y.value)))
                    case TacOp.FToI => Some(IntConst(toI32(Int64(y.value))))
                    case _ => None
                }
            case _ => return None
        }
    }

    // ---------------- 2. 常量传播 ----------------
    // 以基本块为单位做前向数据流分析：IN[B] = 各前驱 OUT 的交集（只保留所有前驱一致的常量），
    // 因此在分支汇合点不会错误地沿用某一条路径上的常量。
    public func constantPropagate(blocks: ArrayList<BasicBlock>): ArrayList<BasicBlock> {
        // 前驱关系
        let preds = HashMap<Int64, ArrayList<Int64>>()
        for (b in blocks) {
            if (!preds.contains(b.label)) {
                preds[b.label] = ArrayList<Int64>()
            }
        }
        for (b in blocks) {
            for (target in successorsOf(b)) {
                match (preds.get(target)) {
                    case Some(ps) => ps.add(b.label)
                    case None =>
                        let ps = ArrayList<Int64>()
                        ps.add(b.label)
                        preds[target] = ps
                }
            }
        }
        // IN/OUT：块标号 -> 常量环境
        let ins = HashMap<Int64, HashMap<String, Operand>>()
        let outs = HashMap<Int64, HashMap<String, Operand>>()
        var changed = true
        var rounds: Int64 = 0
        while (changed && rounds < 50) {
            changed = false
            rounds = rounds + 1
            for (b in blocks) {
                let inEnv = meetOf(b.label, preds, outs)
                let outEnv = transfer(b, inEnv)
                let old = match (outs.get(b.label)) {
                    case Some(m) => m
                    case None => HashMap<String, Operand>()
                }
                if (!sameEnv(old, outEnv)) {
                    changed = true
                }
                ins[b.label] = inEnv
                outs[b.label] = outEnv
            }
        }
        // 按最终 IN 改写指令
        for (b in blocks) {
            let inEnv = match (ins.get(b.label)) {
                case Some(m) => m
                case None => HashMap<String, Operand>()
            }
            // 按最终 IN 改写指令（rewriteBlock 内部按同一规则重新推导环境）
            rewriteBlock(b, inEnv)
        }
        return blocks
    }

    // 汇合：只保留所有前驱都相同的常量；没有前驱（入口块）时为空环境
    private func meetOf(label: Int64, preds: HashMap<Int64, ArrayList<Int64>>, outs: HashMap<Int64, HashMap<String, Operand>>): HashMap<String, Operand> {
        let result = HashMap<String, Operand>()
        let ps = match (preds.get(label)) {
            case Some(x) => x
            case None => ArrayList<Int64>()
        }
        if (ps.size == 0) {
            return result
        }
        let first = match (outs.get(ps[0])) {
            case Some(m) => m
            case None => HashMap<String, Operand>()
        }
        for ((k, v) in first) {
            var allSame = true
            var i: Int64 = 1
            while (i < ps.size) {
                let other = match (outs.get(ps[i])) {
                    case Some(m) => m
                    case None => HashMap<String, Operand>()
                }
                match (other.get(k)) {
                    case Some(o) =>
                        if (operandKey(o) != operandKey(v)) {
                            allSame = false
                        }
                    case None => allSame = false
                }
                i = i + 1
            }
            if (allSame) {
                result[k] = v
            }
        }
        return result
    }

    private func sameEnv(a: HashMap<String, Operand>, b: HashMap<String, Operand>): Bool {
        if (a.size != b.size) {
            return false
        }
        for ((k, v) in a) {
            match (b.get(k)) {
                case Some(o) =>
                    if (operandKey(o) != operandKey(v)) {
                        return false
                    }
                case None => return false
            }
        }
        return true
    }

    // 在给定 IN 环境下计算块出口环境（与改写采用同一规则）
    private func transfer(b: BasicBlock, inEnv: HashMap<String, Operand>): HashMap<String, Operand> {
        let env = cloneEnv(inEnv)
        for (ins in b.instrs) {
            match (ins) {
                case bi: BinInstr => forget(env, bi.dst)
                case ui: UnInstr => forget(env, ui.dst)
                case ci: CopyInstr =>
                    match (substitute(env, ci.src)) {
                        case c: IntConst => env[operandKey(ci.dst)] = c
                        case c: FloatConst => env[operandKey(ci.dst)] = c
                        case _ => forget(env, ci.dst)
                    }
                case li: LoadInstr => forget(env, li.dst)
                case ai: AllocInstr => forget(env, ai.dst)
                case ad: AddrOfInstr => forget(env, ad.dst)
                case cl: CallInstr =>
                    match (cl.dst) {
                        case Some(d) => forget(env, d)
                        case None => ()
                    }
                    // 调用可能改写全局变量：不跨调用传播
                    env.clear()
                case _: StoreInstr => env.clear()
                case _: GotoInstr => env.clear()
                case _: BranchZeroInstr => env.clear()
                case _: BranchNonZeroInstr => env.clear()
                case _: RetInstr => env.clear()
                // 块内标号是控制流汇合点：不跨标号传播
                case _: LabelInstr => env.clear()
                case _ => ()
            }
        }
        return env
    }

    private func rewriteBlock(b: BasicBlock, inEnv: HashMap<String, Operand>): Unit {
        let env = cloneEnv(inEnv)
        let out = ArrayList<Instr>()
        for (ins in b.instrs) {
            match (ins) {
                case bi: BinInstr =>
                    out.add(BinInstr(bi.op, bi.dst, substitute(env, bi.a), substitute(env, bi.b)))
                    forget(env, bi.dst)
                case ui: UnInstr =>
                    out.add(UnInstr(ui.op, ui.dst, substitute(env, ui.a)))
                    forget(env, ui.dst)
                case ci: CopyInstr =>
                    let ns = substitute(env, ci.src)
                    out.add(CopyInstr(ci.dst, ns))
                    match (ns) {
                        case c: IntConst => env[operandKey(ci.dst)] = c
                        case c: FloatConst => env[operandKey(ci.dst)] = c
                        case _ => forget(env, ci.dst)
                    }
                case li: LoadInstr =>
                    out.add(li)
                    forget(env, li.dst)
                case ai: AllocInstr =>
                    out.add(ai)
                    forget(env, ai.dst)
                case ad: AddrOfInstr =>
                    out.add(ad)
                    forget(env, ad.dst)
                case cl: CallInstr =>
                    out.add(cl)
                    match (cl.dst) {
                        case Some(d) => forget(env, d)
                        case None => ()
                    }
                    env.clear()
                case st: StoreInstr =>
                    out.add(st)
                    env.clear()
                case bz: BranchZeroInstr =>
                    out.add(BranchZeroInstr(substitute(env, bz.cond), bz.label))
                    env.clear()
                case bn: BranchNonZeroInstr =>
                    out.add(BranchNonZeroInstr(substitute(env, bn.cond), bn.label))
                    env.clear()
                case lb: LabelInstr =>
                    out.add(lb)
                    env.clear()
                case other => out.add(other)
            }
        }
        b.instrs.clear()
        for (x in out) {
            b.instrs.add(x)
        }
    }

    private func cloneEnv(e: HashMap<String, Operand>): HashMap<String, Operand> {
        let m = HashMap<String, Operand>()
        for ((k, v) in e) {
            m[k] = v
        }
        return m
    }

    // 块的后继标号（块尾跳转/条件跳转，以及紧随其后的块）
    private func successorsOf(b: BasicBlock): ArrayList<Int64> {
        let ss = ArrayList<Int64>()
        if (b.instrs.size > 0) {
            match (b.instrs[b.instrs.size - 1]) {
                case g: GotoInstr => ss.add(g.label)
                case bz: BranchZeroInstr =>
                    ss.add(bz.label)
                case bn: BranchNonZeroInstr =>
                    ss.add(bn.label)
                case _ => ()
            }
        }
        return ss
    }

    private func operandKey(op: Operand): String {
        return match (op) {
            case t: Temp => "t${t.id}"
            case v: Var => v.name
            case c: IntConst => "#i${c.value}"
            case f: FloatConst => "#f${f.text}"
            case _ => "?"
        }
    }

    private func forget(env: HashMap<String, Operand>, op: Operand): Unit {
        let k = operandKey(op)
        if (env.contains(k)) {
            env.remove(k)
        }
    }

    private func substitute(env: HashMap<String, Operand>, op: Operand): Operand {
        match (env.get(operandKey(op))) {
            case Some(c) => return c
            case None => return op
        }
    }

    // ---------------- 3. 死代码删除 ----------------
    public func deadCodeEliminate(blocks: ArrayList<BasicBlock>): ArrayList<BasicBlock> {
        // 迭代：反复收集“被使用”的名字，删除结果从未使用的纯指令
        var changed = true
        while (changed) {
            changed = false
            let used = HashMap<String, Bool>()
            for (b in blocks) {
                for (ins in b.instrs) {
                    for (u in usesOf(ins)) {
                        used[operandKey(u)] = true
                    }
                }
            }
            for (b in blocks) {
                let keep = ArrayList<Instr>()
                for (ins in b.instrs) {
                    match (definedOf(ins)) {
                        case Some(d) =>
                            if (!hasSideEffect(ins) && !used.contains(operandKey(d))) {
                                changed = true
                                continue
                            }
                        case None => ()
                    }
                    keep.add(ins)
                }
                b.instrs.clear()
                for (x in keep) {
                    b.instrs.add(x)
                }
            }
        }
        return blocks
    }

    // 指令是否有可观察的副作用（有则不能删除）
    private func hasSideEffect(ins: Instr): Bool {
        return match (ins) {
            case _: CallInstr => true
            case _: StoreInstr => true
            case _: ParamInstr => true
            case _: RetInstr => true
            case _: GotoInstr => true
            case _: BranchZeroInstr => true
            case _: BranchNonZeroInstr => true
            case _: ZeroInstr => true
            case _: AllocInstr => true
            case _ => false
        }
    }

    private func definedOf(ins: Instr): Option<Operand> {
        return match (ins) {
            case bi: BinInstr => Some(bi.dst)
            case ui: UnInstr => Some(ui.dst)
            case ci: CopyInstr => Some(ci.dst)
            case li: LoadInstr => Some(li.dst)
            case ad: AddrOfInstr => Some(ad.dst)
            case cl: CallInstr => cl.dst
            case _ => None
        }
    }

    private func usesOf(ins: Instr): ArrayList<Operand> {
        let us = ArrayList<Operand>()
        match (ins) {
            case bi: BinInstr =>
                us.add(bi.a)
                us.add(bi.b)
            case ui: UnInstr => us.add(ui.a)
            case ci: CopyInstr => us.add(ci.src)
            case li: LoadInstr => us.add(li.src)
            case ad: AddrOfInstr => us.add(ad.src)
            case st: StoreInstr =>
                us.add(st.dst)
                us.add(st.src)
            case pi: ParamInstr => us.add(pi.value)
            case bz: BranchZeroInstr => us.add(bz.cond)
            case bn: BranchNonZeroInstr => us.add(bn.cond)
            case ri: RetInstr =>
                match (ri.value) {
                    case Some(v) => us.add(v)
                    case None => ()
                }
            case zr: ZeroInstr => us.add(zr.dst)
            case _ => ()
        }
        return us
    }

    // ---------------- 4. 窥孔优化 ----------------
    public func peephole(blocks: ArrayList<BasicBlock>): ArrayList<BasicBlock> {
        for (b in blocks) {
            var i: Int64 = 0
            let out = ArrayList<Instr>()
            while (i < b.instrs.size) {
                let ins = b.instrs[i]
                // add x, 0  ->  复制；mul x, 1  ->  复制（仅整数，保持语义）
                match (ins) {
                    case bi: BinInstr =>
                        match (bi.b) {
                            case c: IntConst =>
                                if (bi.op == TacOp.Add && c.value == 0) {
                                    out.add(CopyInstr(bi.dst, bi.a))
                                    i = i + 1
                                    continue
                                }
                                if (bi.op == TacOp.Mul && c.value == 1) {
                                    out.add(CopyInstr(bi.dst, bi.a))
                                    i = i + 1
                                    continue
                                }
                                if (bi.op == TacOp.Sub && c.value == 0) {
                                    out.add(CopyInstr(bi.dst, bi.a))
                                    i = i + 1
                                    continue
                                }
                            case _ => ()
                        }
                    case _ => ()
                }
                out.add(ins)
                i = i + 1
            }
            // 跳转到紧随其后的标号是无用跳转：删除
            var j: Int64 = 0
            let final = ArrayList<Instr>()
            while (j < out.size) {
                let ins = out[j]
                let nextLabel = nextBlockLabel(blocks, b.label, j, out)
                match (ins) {
                    case g: GotoInstr =>
                        match (nextLabel) {
                            case Some(l) =>
                                if (l == g.label) {
                                    j = j + 1
                                    continue
                                }
                            case None => ()
                        }
                    case _ => ()
                }
                final.add(ins)
                j = j + 1
            }
            b.instrs.clear()
            for (x in final) {
                b.instrs.add(x)
            }
        }
        return blocks
    }

    // 若 out[j] 是跳转且为块尾，则返回下一个基本块的标号
    private func nextBlockLabel(blocks: ArrayList<BasicBlock>, curLabel: Int64, j: Int64, out: ArrayList<Instr>): Option<Int64> {
        if (j != out.size - 1) {
            return None
        }
        var found = false
        for (b in blocks) {
            if (found) {
                return Some(b.label)
            }
            if (b.label == curLabel) {
                found = true
            }
        }
        return None
    }
}

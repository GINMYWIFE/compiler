package sysyc

import std.collection.*
import std.convert.*
import std.deriving.*
import std.io.*

/*
 * TAC 解释器：直接执行编译器生成的中间代码。
 *
 * 用途：作为“所选 IR 的验证方法”，把 TAC 的实际执行结果与 C 参考实现比较，
 * 从而验证前端（词法/语法/语义）与 IR 生成是否保持程序语义。
 *
 * 说明：
 *  - 内存按 4 字节“字”寻址（TAC 的所有 Load/Store 均为 4 字节），
 *    每个地址保存一个 Word（Int32 值或 Float32 值），数组与标量共享同一地址空间；
 *  - int 语义为 32 位有符号整数；float 为 IEEE-754 单精度；
 *  - 每个过程调用分配一个栈帧，局部变量/临时变量/数组都在帧内；
 *  - 运行时库函数按“学生配套”的 sylib 语义实现（putfloat 输出 %a 风格）。
 */

@Derive[Equatable]
public enum Word {
    | I(Int64)
    | F(Float64)
}

class Frame {
    let slots: HashMap<String, Int64>
    let base: Int64
    var top: Int64
    init(base: Int64) {
        this.slots = HashMap<String, Int64>()
        this.base = base
        this.top = base
    }
    func alloc(bytes: Int64): Int64 {
        let addr = top
        top = top + align4(bytes) + 16
        return addr
    }
    func slot(name: String): Int64 {
        match (slots.get(name)) {
            case Some(a) => return a
            case None =>
                let a = alloc(4)
                slots[name] = a
                return a
        }
    }
}

func align4(n: Int64): Int64 {
    return (n + 3) / 4 * 4
}

// 字寻址内存
class Memory {
    let words: HashMap<Int64, Word>
    var next: Int64
    init(start: Int64) {
        this.words = HashMap<Int64, Word>()
        this.next = start
    }
    func alloc(size: Int64): Int64 {
        let a = next
        next = next + align4(if (size < 4) { 4 } else { size }) + 4
        return a
    }
    func store(addr: Int64, w: Word): Unit {
        words[addr] = w
    }
    func load(addr: Int64): Word {
        match (words.get(addr)) {
            case Some(w) => return w
            case None => return Word.I(0)
        }
    }
    func storeI(addr: Int64, v: Int64): Unit {
        words[addr] = Word.I(toI32(v))
    }
    func loadI(addr: Int64): Int64 {
        return match (load(addr)) {
            case Word.I(v) => v
            case Word.F(f) => toI32(Int64(f))
        }
    }
    func storeF(addr: Int64, v: Float64): Unit {
        words[addr] = Word.F(toF32(v))
    }
    func loadF(addr: Int64): Float64 {
        return match (load(addr)) {
            case Word.F(f) => f
            case Word.I(v) => Float64(v)
        }
    }
}

func toI32(v: Int64): Int64 {
    // 取低 32 位并按二进制补码符号扩展（Int32 构造对越界值会抛异常，故手工完成）
    let low = v & 0xFFFFFFFF
    if ((low & 0x80000000) != 0) {
        return low - 0x100000000
    }
    return low
}

// 模拟单精度浮点
func toF32(v: Float64): Float64 {
    return Float64(Float32(v))
}

class RuntimeError <: Exception {
    init(msg: String) {
        super(msg)
    }
}

public class TacVM {
    private let prog: TacProgram
    private let procs: HashMap<String, Proc>
    private let globals: HashMap<String, Int64>
    // 全局变量是否为数组（数组名表示地址）
    private let globalKind: HashMap<String, Bool>
    private let gmem: Memory
    private let stack: Memory
    private var stackTop: Int64 = 0x800000
    private let out: StringBuilder
    // 惰性输入：按需从标准输入读取（无输入需求的程序不会阻塞）
    private let input: RuneInput
    // getfloat 的浮点结果（CallInstr 处取出）
    private var pendingF: Option<Float64> = None

    public init(prog: TacProgram, src: InputStream) {
        this.prog = prog
        this.procs = HashMap<String, Proc>()
        this.globals = HashMap<String, Int64>()
        this.globalKind = HashMap<String, Bool>()
        this.out = StringBuilder()
        this.input = RuneInput(src)
        for (p in prog.procs) {
            procs[p.name] = p
        }
        this.gmem = Memory(0x100000)
        for (g in prog.globals) {
            let count = g.totalCount()
            let addr = gmem.alloc(count * 4)
            globals[g.name] = addr
            globalKind[g.name] = g.dims.size > 0
            var k: Int64 = 0
            while (k < count) {
                let text = if (k < g.initData.size) { g.initData[k] } else { "0" }
                if (g.base == BaseType.Float) {
                    gmem.storeF(addr + k * 4, Float64.parse(text))
                } else {
                    gmem.storeI(addr + k * 4, Int64.parse(text))
                }
                k = k + 1
            }
        }
        this.stack = Memory(0x800000)
    }

    private var mainResult: Int64 = 0
    // 最近一次函数调用的返回值（保留 int/float 类型）
    private var retWord: Word = Word.I(0)
    // 最近一次 return 指令的值（保留 int/float 类型）
    private var lastRet: Word = Word.I(0)

    public func output(): String {
        return out.toString()
    }

    // 被解释程序 main 的返回值，用作进程退出码
    public func exitStatus(): Int64 {
        return mainResult
    }

    public func run(): Int64 {
        mainResult = callProc("main", ArrayList<Word>())
        return mainResult
    }

    private func callProc(name: String, args: ArrayList<Word>): Int64 {
        match (callBuiltin(name, args)) {
            case Some(w) =>
                retWord = w
                return w.letInt()
            case None => ()
        }
        let proc = match (procs.get(name)) {
            case Some(p) => p
            case None => throw RuntimeError("undefined function ${name}")
        }
        let frame = Frame(stackTop)
        stackTop = stackTop + 0x10000
        // 形参（实参在进入被调函数前已全部求值）
        var i: Int64 = 0
        for (p in proc.params) {
            let a = frame.slot(p.name)
            if (args.size > i) {
                stack.store(a, args[i])
            }
            i = i + 1
        }
        let ret = execute(proc, frame)
        retWord = lastRet
        stackTop = stackTop - 0x10000
        return ret
    }

    // 内置 I/O 函数：返回值为函数结果；非内置函数返回 None
    private func callBuiltin(name: String, args: ArrayList<Word>): Option<Word> {
        match (name) {
            case "getint" => return Some(Word.I(getInt()))
            case "getch" => return Some(Word.I(getCh()))
            case "getfloat" => return Some(Word.F(getFloat()))
            case "putint" =>
                out.append("${args[0].letInt()}")
                return Some(Word.I(0))
            case "putch" =>
                out.append(Rune(UInt32(args[0].letInt() & 0x10FFFF)).toString())
                return Some(Word.I(0))
            case "putfloat" =>
                out.append(formatHexFloat(args[0].letFloat32()))
                return Some(Word.I(0))
            case "getarray" =>
                let addr = args[0].letInt()
                let n = getInt()
                var k: Int64 = 0
                while (k < n) {
                    gmem.storeI(addr + k * 4, getInt())
                    k = k + 1
                }
                return Some(Word.I(n))
            case "getfarray" =>
                let addr = args[0].letInt()
                let n = getInt()
                var k: Int64 = 0
                while (k < n) {
                    gmem.storeF(addr + k * 4, getFloat())
                    k = k + 1
                }
                return Some(Word.I(n))
            case "putarray" =>
                let n = args[0].letInt()
                let addr = args[1].letInt()
                let sb = StringBuilder()
                sb.append("${n}:")
                var k: Int64 = 0
                while (k < n) {
                    sb.append(" ${gmem.loadI(addr + k * 4)}")
                    k = k + 1
                }
                out.append(sb.toString())
                out.append("\n")
                return Some(Word.I(0))
            case "putfarray" =>
                let n = args[0].letInt()
                let addr = args[1].letInt()
                let sb = StringBuilder()
                sb.append("${n}:")
                var k: Int64 = 0
                while (k < n) {
                    sb.append(" ${formatHexFloat(gmem.loadF(addr + k * 4))}")
                    k = k + 1
                }
                out.append(sb.toString())
                out.append("\n")
                return Some(Word.I(0))
            case _ => return None
        }
    }

    // 执行过程体，返回 return 值
    private func execute(proc: Proc, frame: Frame): Int64 {
        let labels = HashMap<Int64, Int64>()
        var idx: Int64 = 0
        let flat = ArrayList<Instr>()
        for (b in proc.blocks) {
            // 块头标号：占位记录，实际跳到该块的入口
            labels[b.label] = idx
            for (ins in b.instrs) {
                // 块内标号（如 if/while 展开产生的）也登记到同一位置
                match (ins) {
                    case li: LabelInstr => labels[li.label] = idx
                    case _ => ()
                }
                flat.add(ins)
                idx = idx + 1
            }
        }
        var pc: Int64 = 0
        // 参数暂存
        let pending = ArrayList<Word>()
        while (pc < flat.size) {
            let ins = flat[pc]
            pc = pc + 1
            match (ins) {
                case g: GotoInstr =>
                    pc = jumpTarget(labels, g.label, proc.name)
                case bz: BranchZeroInstr =>
                    let v = readVal(frame, bz.cond)
                    if (v.letInt() == 0) {
                        pc = jumpTarget(labels, bz.label, proc.name)
                    }
                case bn: BranchNonZeroInstr =>
                    let v = readVal(frame, bn.cond)
                    if (v.letInt() != 0) {
                        pc = jumpTarget(labels, bn.label, proc.name)
                    }
                case lb: LabelInstr => ()
                case cm: CommentInstr => ()
                case al: AllocInstr =>
                    let addr = frame.alloc(al.size)
                    writeVal(frame, al.dst, Word.I(addr))
                case zr: ZeroInstr =>
                    let base = readVal(frame, zr.dst).letInt()
                    var k: Int64 = 0
                    while (k < zr.size / 4) {
                        stack.store(base + k * 4, Word.I(0))
                        k = k + 1
                    }
                case pi: ParamInstr =>
                    pending.add(readVal(frame, pi.value))
                case ci: CallInstr =>
                    callProc(ci.callee, pending)
                    pending.clear()
                    match (ci.dst) {
                        case Some(d) => writeVal(frame, d, retWord)
                        case None => ()
                    }
                case ri: RetInstr =>
                    lastRet = match (ri.value) {
                        case Some(v) => readVal(frame, v)
                        case None => Word.I(0)
                    }
                    return lastRet.letInt()
                case ld: LoadInstr =>
                    let addr = readVal(frame, ld.src).letInt()
                    writeVal(frame, ld.dst, stack.load(addr))
                case st: StoreInstr =>
                    let addr = readVal(frame, st.dst).letInt()
                    stack.store(addr, readVal(frame, st.src))
                case ad: AddrOfInstr =>
                    writeVal(frame, ad.dst, Word.I(addrOf(frame, ad.src)))
                case cp: CopyInstr =>
                    writeVal(frame, cp.dst, readVal(frame, cp.src))
                case bi: BinInstr =>
                    let x = readVal(frame, bi.a)
                    let y = readVal(frame, bi.b)
                    writeVal(frame, bi.dst, evalBin(bi.op, x, y))
                case ui: UnInstr =>
                    let x = readVal(frame, ui.a)
                    writeVal(frame, ui.dst, evalUn(ui.op, x))
                case _ => ()
            }
        }
        return 0
    }

    private func jumpTarget(labels: HashMap<Int64, Int64>, label: Int64, proc: String): Int64 {
        match (labels.get(label)) {
            case Some(i) => return i
            case None => throw RuntimeError("undefined label L${label} in ${proc}")
        }
    }

    private func addrOf(frame: Frame, op: Operand): Int64 {
        return match (op) {
            case v: Var =>
                match (globals.get(v.name)) {
                    case Some(a) => a
                    case None => frame.slot(v.name)
                }
            case _ => readVal(frame, op).letInt()
        }
    }

    private func readVal(frame: Frame, op: Operand): Word {
        return match (op) {
            case t: Temp => stack.load(frame.slot("t${t.id}"))
            case v: Var =>
                match (globals.get(v.name)) {
                    // 全局变量：按其类型读出值（数组名作为首地址）
                    case Some(a) =>
                        match (globalKind.get(v.name)) {
                            case Some(k) => if (k) { Word.I(a) } else { gmem.load(a) }
                            case None => gmem.load(a)
                        }
                    case None => stack.load(frame.slot(v.name))
                }
            case c: IntConst => Word.I(c.value)
            case f: FloatConst => Word.F(f.value)
            case _ => Word.I(0)
        }
    }

    private func writeVal(frame: Frame, op: Operand, w: Word): Unit {
        match (op) {
            case t: Temp => stack.store(frame.slot("t${t.id}"), w)
            case v: Var =>
                match (globals.get(v.name)) {
                    case Some(a) => gmem.store(a, w)
                    case None => stack.store(frame.slot(v.name), w)
                }
            case _ => ()
        }
    }

    private func evalBin(op: TacOp, x: Word, y: Word): Word {
        return match (op) {
            case TacOp.Add => Word.I(toI32(x.letInt() + y.letInt()))
            case TacOp.Sub => Word.I(toI32(x.letInt() - y.letInt()))
            case TacOp.Mul => Word.I(toI32(x.letInt() * y.letInt()))
            case TacOp.Div => Word.I(if (y.letInt() == 0) { 0 } else { toI32(x.letInt() / y.letInt()) })
            case TacOp.Mod => Word.I(if (y.letInt() == 0) { 0 } else { toI32(x.letInt() % y.letInt()) })
            case TacOp.FAdd => Word.F(toF32(x.letFloat() + y.letFloat()))
            case TacOp.FSub => Word.F(toF32(x.letFloat() - y.letFloat()))
            case TacOp.FMul => Word.F(toF32(x.letFloat() * y.letFloat()))
            case TacOp.FDiv => Word.F(toF32(x.letFloat() / y.letFloat()))
            case TacOp.Lt => Word.I(if (x.letInt() < y.letInt()) { 1 } else { 0 })
            case TacOp.Gt => Word.I(if (x.letInt() > y.letInt()) { 1 } else { 0 })
            case TacOp.Le => Word.I(if (x.letInt() <= y.letInt()) { 1 } else { 0 })
            case TacOp.Ge => Word.I(if (x.letInt() >= y.letInt()) { 1 } else { 0 })
            case TacOp.Eq => Word.I(if (x.letInt() == y.letInt()) { 1 } else { 0 })
            case TacOp.Ne => Word.I(if (x.letInt() != y.letInt()) { 1 } else { 0 })
            case TacOp.FLt => Word.I(if (x.letFloat() < y.letFloat()) { 1 } else { 0 })
            case TacOp.FGt => Word.I(if (x.letFloat() > y.letFloat()) { 1 } else { 0 })
            case TacOp.FLe => Word.I(if (x.letFloat() <= y.letFloat()) { 1 } else { 0 })
            case TacOp.FGe => Word.I(if (x.letFloat() >= y.letFloat()) { 1 } else { 0 })
            case TacOp.FEq => Word.I(if (x.letFloat() == y.letFloat()) { 1 } else { 0 })
            case TacOp.FNe => Word.I(if (x.letFloat() != y.letFloat()) { 1 } else { 0 })
            case _ => Word.I(0)
        }
    }

    private func evalUn(op: TacOp, x: Word): Word {
        return match (op) {
            case TacOp.Neg => Word.I(toI32(-x.letInt()))
            case TacOp.FNeg => Word.F(-x.letFloat())
            case TacOp.Not => Word.I(if (x.letInt() == 0) { 1 } else { 0 })
            case TacOp.IToF => Word.F(toF32(Float64(x.letInt())))
            case TacOp.FToI => Word.I(toI32(Int64(x.letFloat())))
            case _ => x
        }
    }

    // ---------------- 输入 ----------------
    // 惰性读取：只有程序真正调用 getint/getch/getfloat/getarray 等函数时才从标准输入读数，
    // 因此在交互式终端下运行不需要输入的程序不会阻塞等待输入。

    private func skipSpace(): Unit {
        var go = true
        while (go) {
            match (input.peek()) {
                case Some(r) => if (r.isAsciiWhiteSpace()) { input.next() } else { go = false }
                case None => go = false
            }
        }
    }

    private func getCh(): Int64 {
        match (input.next()) {
            case Some(r) => return Int64(UInt32.parse(r.toString()))
            case None => return -1
        }
    }

    private func getInt(): Int64 {
        skipSpace()
        var negative = false
        match (input.peek()) {
            case Some(r) =>
                if (r == r'-' || r == r'+') {
                    negative = r == r'-'
                    input.next()
                }
            case None => ()
        }
        var v: Int64 = 0
        var go = true
        while (go) {
            match (input.peek()) {
                case Some(r) =>
                    if (r.isAsciiNumber()) {
                        v = v * 10 + Int64(UInt32.parse(r.toString()))
                        input.next()
                    } else {
                        go = false
                    }
                case None => go = false
            }
        }
        return if (negative) { -v } else { v }
    }

    private func getFloat(): Float64 {
        skipSpace()
        let sb = StringBuilder()
        var go = true
        while (go) {
            match (input.peek()) {
                case Some(r) =>
                    if (r.isAsciiWhiteSpace()) {
                        go = false
                    } else {
                        sb.append(r.toString())
                        input.next()
                    }
                case None => go = false
            }
        }
        return toF32(parseFloatText(sb.toString()))
    }
}

// 惰性字符输入：按需从字节流读取并解码 UTF-8，支持 pushback 与开头 BOM 跳过。
class RuneInput {
    private let src: InputStream
    private let pushback: ArrayList<UInt8>
    private var atStart: Bool
    private var cached: Option<Rune>
    private var cachedValid: Bool
    private var eof: Bool

    init(src: InputStream) {
        this.src = src
        this.pushback = ArrayList<UInt8>()
        this.atStart = true
        this.cached = None
        this.cachedValid = false
        this.eof = false
    }

    func peek(): Option<Rune> {
        if (!cachedValid && !eof) {
            cached = readRune()
            cachedValid = true
            match (cached) {
                case None => eof = true
                case Some(_) => ()
            }
        }
        if (eof) {
            return None
        }
        return cached
    }

    func next(): Option<Rune> {
        let r = peek()
        cachedValid = false
        cached = None
        return r
    }

    private func readByte(): Option<UInt8> {
        if (pushback.size > 0) {
            let b = pushback[pushback.size - 1]
            pushback.remove(at: pushback.size - 1)
            return Some(b)
        }
        let buf = Array<UInt8>(1, repeat: 0)
        let n = try {
            src.read(buf)
        } catch (e: Exception) {
            0
        }
        if (n <= 0) {
            return None
        }
        return Some(buf[0])
    }

    private func unread(b: UInt8): Unit {
        pushback.add(b)
    }

    private func readRune(): Option<Rune> {
        var b0 = match (readByte()) {
            case Some(b) => b
            case None => return None
        }
        // 跳过开头的 UTF-8 BOM（部分 shell 向子进程管道写入时会附加 BOM）
        if (atStart) {
            atStart = false
            if (b0 == 0xEF) {
                let b1 = readByte()
                let b2 = readByte()
                match (b1) {
                    case Some(x) =>
                        match (b2) {
                            case Some(y) =>
                                if (x == 0xBB && y == 0xBF) {
                                    match (readByte()) {
                                        case Some(b) => b0 = b
                                        case None => return None
                                    }
                                } else {
                                    unread(y)
                                    unread(x)
                                }
                            case None => unread(x)
                        }
                    case None => ()
                }
            }
        }
        let extra = if (b0 < 0x80) {
            0
        } else if (b0 < 0xE0) {
            1
        } else if (b0 < 0xF0) {
            2
        } else {
            3
        }
        let bytes = ArrayList<UInt8>()
        bytes.add(b0)
        var k = 0
        while (k < extra) {
            match (readByte()) {
                case Some(b) => bytes.add(b)
                case None => ()
            }
            k = k + 1
        }
        let text = try {
            String.fromUtf8(bytes.toArray())
        } catch (e: Exception) {
            "?"
        }
        let runes = text.toRuneArray()
        if (runes.size == 0) {
            return None
        }
        return Some(runes[0])
    }
}

// 供解释器使用的 Word 取值辅助
extend Word {
    func letInt(): Int64 {
        return match (this) {
            case Word.I(v) => v
            case Word.F(f) => toI32(Int64(f))
        }
    }
    func letFloat(): Float64 {
        return match (this) {
            case Word.I(v) => Float64(v)
            case Word.F(f) => f
        }
    }
    func letFloat32(): Float64 {
        return toF32(letFloat())
    }
}

// 解析十进制/十六进制浮点文本
func parseFloatText(text: String): Float64 {
    if (text.startsWith("0x") || text.startsWith("0X")) {
        return parseHexFloatText(text)
    }
    return Float64.parse(text)
}

func parseHexFloatText(text: String): Float64 {
    let runes = text.toRuneArray()
    var i: Int64 = 2
    var mantissa: Float64 = 0.0
    while (i < runes.size && runes[i].isAsciiHex()) {
        mantissa = mantissa * 16.0 + hexVal(runes[i])
        i = i + 1
    }
    if (i < runes.size && runes[i] == r'.') {
        i = i + 1
        var scale: Float64 = 1.0 / 16.0
        while (i < runes.size && runes[i].isAsciiHex()) {
            mantissa = mantissa + hexVal(runes[i]) * scale
            scale = scale / 16.0
            i = i + 1
        }
    }
    var exp: Int64 = 0
    if (i < runes.size && (runes[i] == r'p' || runes[i] == r'P')) {
        i = i + 1
        var negative = false
        if (i < runes.size && (runes[i] == r'+' || runes[i] == r'-')) {
            negative = runes[i] == r'-'
            i = i + 1
        }
        while (i < runes.size && runes[i].isAsciiNumber()) {
            exp = exp * 10 + Int64(UInt32.parse(runes[i].toString()))
            i = i + 1
        }
        if (negative) {
            exp = -exp
        }
    }
    var factor: Float64 = 1.0
    var k: Int64 = 0
    while (k < exp) {
        factor = factor * 2.0
        k = k + 1
    }
    while (k > exp) {
        factor = factor / 2.0
        k = k - 1
    }
    return mantissa * factor
}

func hexVal(c: Rune): Float64 {
    if (c >= r'0' && c <= r'9') {
        return Float64(UInt32.parse(c.toString()))
    }
    return Float64(UInt32.parse(c.toString(), radix: 16))
}

// 按 C 的 %a 格式输出单精度浮点（用于与参考输出比较）
public func formatHexFloat(v: Float64): String {
    let f = toF32(v)
    if (f == 0.0) {
        return "0x0p+0"
    }
    var negative = false
    var x = f
    if (x < 0.0) {
        negative = true
        x = -x
    }
    var exp: Int64 = 0
    while (x >= 2.0) {
        x = x / 2.0
        exp = exp + 1
    }
    while (x < 1.0) {
        x = x * 2.0
        exp = exp - 1
    }
    // 尾数转为十六进制：一位整数 + 13 位小数（单精度 24 位有效位）
    var mant = x
    let intPart: Int64 = Int64(mant)
    mant = mant - Float64(intPart)
    let sb = StringBuilder()
    if (negative) {
        sb.append("-")
    }
    sb.append("0x${intPart.toString(radix: 16)}")
    let frac = mant * 16.0
    // 去掉末尾的 0，模仿 glibc %a 的最短表示
    var digits = ArrayList<Int64>()
    var m = frac
    var k: Int64 = 0
    while (k < 13) {
        let d: Int64 = Int64(m)
        digits.add(d)
        m = (m - Float64(d)) * 16.0
        k = k + 1
    }
    // 四舍五入：若剩余部分 >= 0.5 个最低位则进位
    if (m >= 8.0) {
        var j = digits.size - 1
        while (j >= 0) {
            digits[j] = digits[j] + 1
            if (digits[j] < 16) {
                break
            }
            digits[j] = 0
            j = j - 1
        }
    }
    var last = digits.size
    while (last > 0 && digits[last - 1] == 0) {
        last = last - 1
    }
    if (last > 0) {
        sb.append(".")
        var j: Int64 = 0
        while (j < last) {
            sb.append(digits[j].toString(radix: 16))
            j = j + 1
        }
    }
    sb.append("p+${exp}")
    return sb.toString()
}

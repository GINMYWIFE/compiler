package sysyc

import std.collection.*
import std.convert.*
import std.math.*

/*
 * 中间代码（TAC）生成。
 *
 * 约定：
 *  - 标量变量直接用 Var 操作数表示；
 *  - 数组变量（含指针形参、全局数组）的 Var 值表示“首元素地址”，
 *    数组元素访问统一换算为“基址 + 字节偏移”，再用 Load/Store 读写；
 *  - 局部数组在声明处用 AllocInstr 在栈帧中分配空间；
 *  - 短路求值 && 与 || 用分支与标号展开，保证副作用只在需要时发生；
 *  - 所有算术在 TAC 层面保留 int/float 两类指令，混算时插入 IToF/FToI 转换。
 */

// 声明信息（IR 生成阶段自建的作用域）
public class DeclInfo {
    public let ty: TypeInfo
    public let declType: Type
    public let isConst: Bool
    public let constValue: Option<ConstVal>
    public init(ty: TypeInfo, declType: Type, isConst: Bool, constValue: Option<ConstVal>) {
        this.ty = ty
        this.declType = declType
        this.isConst = isConst
        this.constValue = constValue
    }
}

public class DeclScope {
    public let parent: Option<DeclScope>
    private let table: HashMap<String, DeclInfo>
    // 同名变量遮蔽时的唯一名字（如块内再次声明的同名变量）
    private let aliases: HashMap<String, String>
    public init(parent: Option<DeclScope>) {
        this.parent = parent
        this.table = HashMap<String, DeclInfo>()
        this.aliases = HashMap<String, String>()
    }
    public func define(name: String, info: DeclInfo): Unit {
        table[name] = info
    }
    // 遮蔽外层同名符号：在表中登记唯一名字，供 IR 读写时使用
    public func defineAlias(name: String, unique: String, info: DeclInfo): Unit {
        table[name] = info
        aliases[name] = unique
    }
    public func alias(name: String): Option<String> {
        match (aliases.get(name)) {
            case Some(u) => return Some(u)
            case None =>
                match (parent) {
                    case Some(p) => return p.alias(name)
                    case None => return None
                }
        }
    }
    public func resolve(name: String): Option<DeclInfo> {
        match (table.get(name)) {
            case Some(d) => return Some(d)
            case None =>
                match (parent) {
                    case Some(p) => return p.resolve(name)
                    case None => return None
                }
        }
    }
}

public class FunctionSig {
    public let ret: TypeInfo
    public let params: ArrayList<ParamInfo>
    public init(ret: TypeInfo, params: ArrayList<ParamInfo>) {
        this.ret = ret
        this.params = params
    }
}

public class IrGen {
    private let diags: DiagBag
    private let globalScope: DeclScope
    private let globalConsts: ConstEval
    private let sigs: HashMap<String, FunctionSig>
    private var scope: DeclScope
    private var consts: ConstEval

    // 当前函数的状态
    private var blocks: ArrayList<BasicBlock>
    private var current: BasicBlock
    private var tempCount: Int64 = 0
    private var labelCount: Int64 = 0
    private var procName: String = ""
    private var retBase: BaseType = BaseType.Int
    private var retSlot: Option<Operand> = None

    public let globals: ArrayList<GlobalVar>
    public let procs: ArrayList<Proc>

    public init(diags: DiagBag) {
        this.diags = diags
        this.globalScope = DeclScope(None)
        this.scope = globalScope
        this.globalConsts = ConstEval.empty()
        this.consts = globalConsts
        this.sigs = HashMap<String, FunctionSig>()
        this.blocks = ArrayList<BasicBlock>()
        this.current = BasicBlock(0)
        this.globals = ArrayList<GlobalVar>()
        this.procs = ArrayList<Proc>()
        registerBuiltins()
    }

    private func registerBuiltins(): Unit {
        sig("getint", TypeInfo.ScalarI, [])
        sig("getch", TypeInfo.ScalarI, [])
        sig("getfloat", TypeInfo.ScalarF, [])
        sig("getarray", TypeInfo.ScalarI, [ParamInfo("a", Type.array(BaseType.Int, ArrayList<Int64>([-1])), true)])
        sig("getfarray", TypeInfo.ScalarI, [ParamInfo("a", Type.array(BaseType.Float, ArrayList<Int64>([-1])), true)])
        sig("putint", TypeInfo.Void, [ParamInfo("a", Type.scalar(BaseType.Int), false)])
        sig("putch", TypeInfo.Void, [ParamInfo("a", Type.scalar(BaseType.Int), false)])
        sig("putfloat", TypeInfo.Void, [ParamInfo("a", Type.scalar(BaseType.Float), false)])
        sig("putarray", TypeInfo.Void, [
            ParamInfo("n", Type.scalar(BaseType.Int), false),
            ParamInfo("a", Type.array(BaseType.Int, ArrayList<Int64>([-1])), true)])
        sig("putfarray", TypeInfo.Void, [
            ParamInfo("n", Type.scalar(BaseType.Int), false),
            ParamInfo("a", Type.array(BaseType.Float, ArrayList<Int64>([-1])), true)])
    }

    private func sig(name: String, ret: TypeInfo, params: Array<ParamInfo>): Unit {
        sigs[name] = FunctionSig(ret, ArrayList<ParamInfo>(params))
    }

    public func generate(unit: CompUnit): TacProgram {
        // 先登记全局函数与全局变量
        for (item in unit.items) {
            match (item) {
                case fd: FuncDef =>
                    let ps = ArrayList<ParamInfo>()
                    for (p in fd.params) {
                        let dims = ArrayList<Int64>()
                        if (p.isArray) {
                            dims.add(-1)
                            for (e in p.dimExprs) {
                                dims.add(evalConstInt(e))
                            }
                        }
                        ps.add(ParamInfo(p.name, if (p.isArray) { Type.array(p.ty.base, dims) } else { Type.scalar(p.ty.base) }, p.isArray))
                    }
                    sigs[fd.name] = FunctionSig(funcRetInfo(fd.retType), ps)
                case vd: VarDeclNode =>
                    for (d in vd.decl.defs) {
                        let dims = evalDims(d.dimExprs)
                        let declType = if (dims.size == 0) { Type.scalar(vd.decl.base) } else { Type.array(vd.decl.base, dims) }
                        let info = if (dims.size > 0) { arrayOf(vd.decl.base) } else { scalarOf(vd.decl.base) }
                        var cv: Option<ConstVal> = None
                        if (vd.decl.isConst) {
                            match (d.initValue) {
                                case Some(ie: ExprInit) =>
                                    cv = globalConsts.eval(ie.expr)
                                    match (cv) {
                                        case Some(v) => globalConsts.bind(d.name, v)
                                        case None => ()
                                    }
                                case _ => ()
                            }
                        }
                        globalScope.define(d.name, DeclInfo(info, declType, vd.decl.isConst, cv))
                    }
                case _ => ()
            }
        }
        // 再生成全局变量数据
        for (item in unit.items) {
            match (item) {
                case vd: VarDeclNode => genGlobalDecl(vd.decl)
                case _ => ()
            }
        }
        // 最后生成各函数
        for (item in unit.items) {
            match (item) {
                case fd: FuncDef => genFunc(fd)
                case _ => ()
            }
        }
        return TacProgram(procs, globals)
    }

    private func funcRetInfo(ret: BaseType): TypeInfo {
        return match (ret) {
            case BaseType.Int => TypeInfo.ScalarI
            case BaseType.Float => TypeInfo.ScalarF
            case BaseType.Void => TypeInfo.Void
        }
    }

    // ---------------- 工具 ----------------

    private func newTemp(): Operand {
        let t = Temp(tempCount)
        tempCount = tempCount + 1
        return t
    }

    private func newLabel(): Int64 {
        let l = labelCount
        labelCount = labelCount + 1
        return l
    }

    private func emit(i: Instr): Unit {
        current.instrs.add(i)
    }


    // 结束当前块并跳转到给定标号
    private func jumpTo(label: Int64): Unit {
        emit(GotoInstr(label))
    }

    private func evalDims(dimExprs: ArrayList<Expr>): ArrayList<Int64> {
        let dims = ArrayList<Int64>()
        for (e in dimExprs) {
            dims.add(evalConstInt(e))
        }
        return dims
    }

    private func evalConstInt(e: Expr): Int64 {
        match (consts.eval(e)) {
            case Some(ConstVal.IntVal(i)) => return i
            case _ => return 1
        }
    }

    // ---------------- 全局变量 ----------------

    private func genGlobalDecl(decl: VarDecl): Unit {
        for (d in decl.defs) {
            let dims = evalDims(d.dimExprs)
            let total = totalCount(dims)
            let data = ArrayList<String>()
            if (d.initValue.isSome()) {
                match (d.initValue) {
                    case Some(initVal) =>
                        let iv = initVal
                        flattenInit(iv, decl.base, dims, 0, data)
                    case None => ()
                }
            }
            // 补齐到数组总长度（全局未初始化部分为零）
            while (data.size < total) {
                data.add(zeroText(decl.base))
            }
            globals.add(GlobalVar(d.name, decl.base, dims, decl.isConst, data))
        }
    }

    private func totalCount(dims: ArrayList<Int64>): Int64 {
        var n: Int64 = 1
        for (d in dims) {
            n = n * d
        }
        return n
    }

    private func zeroText(base: BaseType): String {
        return if (base == BaseType.Float) { "0.0" } else { "0" }
    }

    private func subCount(dims: ArrayList<Int64>, from: Int64): Int64 {
        var n: Int64 = 1
        var i = from
        while (i < dims.size) {
            n = n * dims[i]
            i = i + 1
        }
        return n
    }

    // 把初始化列表展开为一维数据
    private func flattenInit(v: InitValue, base: BaseType, dims: ArrayList<Int64>, level: Int64, out: ArrayList<String>): Unit {
        match (v) {
            case e: ExprInit =>
                match (consts.eval(e.expr)) {
                    case Some(ConstVal.IntVal(i)) => out.add("${i}")
                    case Some(ConstVal.FloatVal(f)) => out.add(floatText(f))
                    case None => out.add(zeroText(base))
                }
            case li: ListInit =>
                if (level >= dims.size) {
                    // 多余的嵌套，按元素逐个展开
                    for (it in li.items) {
                        flattenInit(it, base, dims, level, out)
                    }
                    return
                }
                let sub = subCount(dims, level + 1)
                for (it in li.items) {
                    let before = out.size
                    flattenInit(it, base, dims, level + 1, out)
                    // 若子项展开不足 sub，则补齐
                    let produced = out.size - before
                    var k = produced
                    while (k < sub) {
                        out.add(zeroText(base))
                        k = k + 1
                    }
                }
            case _ => ()
        }
    }

    // ---------------- 函数 ----------------

    private func genFunc(fd: FuncDef): Unit {
        procName = fd.name
        retBase = fd.retType
        tempCount = 0
        labelCount = 0
        blocks = ArrayList<BasicBlock>()
        current = BasicBlock(newLabel())
        blocks.add(current)
        scope = DeclScope(Some(globalScope))
        consts = ConstEval.empty()
        // 形参登记
        let paramInfos = ArrayList<ParamInfo>()
        for (p in fd.params) {
            let dims = ArrayList<Int64>()
            if (p.isArray) {
                dims.add(-1)
                for (e in p.dimExprs) {
                    dims.add(evalConstInt(e))
                }
            }
            let pty = if (p.isArray) { Type.array(p.ty.base, dims) } else { Type.scalar(p.ty.base) }
            let info = if (p.isArray) { arrayOf(p.ty.base) } else { scalarOf(p.ty.base) }
            scope.define(p.name, DeclInfo(info, pty, false, None))
            paramInfos.add(ParamInfo(p.name, pty, p.isArray))
        }
        genBlockBody(fd.body)
        // 函数末尾补充返回
        if (!current.terminated()) {
            if (fd.retType == BaseType.Void) {
                emit(RetInstr(None))
            } else {
                emit(RetInstr(Some(if (fd.retType == BaseType.Float) { FloatConst(0.0, "0.0") } else { IntConst(0) })))
            }
        }
        procs.add(Proc(fd.name, fd.retType, paramInfos, blocks))
        scope = globalScope
    }

    // ---------------- 语句 ----------------

    private func genBlockBody(b: BlockStmt): Unit {
        scope = DeclScope(Some(scope))
        consts.pushScope()
        for (item in b.items) {
            match (item) {
                case d: DeclItem =>
                    match (d.decl) {
                        case vd: VarDeclNode => genLocalDecl(vd.decl)
                        case _ => ()
                    }
                case s: StmtItem => genStmt(s.stmt)
                case _ => ()
            }
        }
        consts.popScope()
        match (scope.parent) {
            case Some(p) => scope = p
            case None => ()
        }
    }

    // 同名变量被内层作用域遮蔽时，为其生成唯一名字（如 a$a1）
    private var shadowCount: Int64 = 0

    private func storageName(name: String): String {
        shadowCount = shadowCount + 1
        return "${name}#${shadowCount}"
    }

    private func genLocalDecl(decl: VarDecl): Unit {
        for (d in decl.defs) {
            let dims = evalDims(d.dimExprs)
            let total = totalCount(dims)
            let info = if (dims.size > 0) { arrayOf(decl.base) } else { scalarOf(decl.base) }
            // 与外层同名的局部变量使用唯一名字，避免覆盖外层存储
            let shadowed = scope.resolve(d.name).isSome()
            let store = if (shadowed) { storageName(d.name) } else { d.name }
            if (dims.size == 0) {
                // 标量
                var cv: Option<ConstVal> = None
                if (decl.isConst) {
                    match (d.initValue) {
                        case Some(ie: ExprInit) => cv = consts.eval(ie.expr)
                        case _ => ()
                    }
                    match (cv) {
                        case Some(v) => consts.bind(d.name, v)
                        case None => ()
                    }
                }
                scope.defineAlias(d.name, store, DeclInfo(info, Type.scalar(decl.base), decl.isConst, cv))
                if (!decl.isConst) {
                    match (d.initValue) {
                        case Some(ie: ExprInit) =>
                            let v = genValueAs(ie.expr, decl.base)
                            emit(CopyInstr(Var(store), v))
                        case _ =>
                            emit(CopyInstr(Var(store), zeroOperand(decl.base)))
                    }
                }
            } else {
                // 数组：分配空间
                let bytes = total * 4
                emit(AllocInstr(Var(store), bytes))
                scope.defineAlias(d.name, store, DeclInfo(info, Type.array(decl.base, dims), decl.isConst, None))
                match (d.initValue) {
                    case Some(li: ListInit) =>
                        let list = li
                        let data = ArrayList<String>()
                        flattenInit(list, decl.base, dims, 0, data)
                        // 写入初始化数据，其余元素清零
                        var idx: Int64 = 0
                        while (idx < total) {
                            let text = if (idx < data.size) { data[idx] } else { zeroText(decl.base) }
                            let value = parseDataOperand(decl.base, text)
                            let addr = elementAddr(Var(store), idx)
                            emit(StoreInstr(addr, value))
                            idx = idx + 1
                        }
                    case Some(ie: ExprInit) =>
                        // 标量初始化列表用于数组时非法，语义阶段已报告
                        let v = genValueAs(ie.expr, decl.base)
                        emit(StoreInstr(Var(store), v))
                    case _ =>
                        emit(ZeroInstr(Var(store), bytes))
                }
            }
        }
    }

    private func zeroOperand(base: BaseType): Operand {
        return if (base == BaseType.Float) { FloatConst(0.0, "0.0") } else { IntConst(0) }
    }

    private func parseDataOperand(base: BaseType, text: String): Operand {
        if (base == BaseType.Float) {
            let f = Float64.parse(text)
            return FloatConst(f, text)
        }
        return IntConst(Int64.parse(text))
    }

    // 计算数组第 idx 个元素的地址：base + idx*4
    private func elementAddr(base: Operand, idx: Int64): Operand {
        if (idx == 0) {
            return base
        }
        let off = newTemp()
        emit(BinInstr(TacOp.Mul, off, IntConst(idx), IntConst(4)))
        let addr = newTemp()
        emit(BinInstr(TacOp.Add, addr, base, off))
        return addr
    }

    private func genStmt(s: Stmt): Unit {
        match (s) {
            case b: BlockStmt => genBlockBody(b)
            case e: ExprStmt => genExpr(e.expr)
            case a: AssignStmt => genAssign(a)
            case i: IfStmt => genIf(i)
            case w: WhileStmt => genWhile(w)
            case r: ReturnStmt => genReturn(r)
            case _: BreakStmt => breakTarget()
            case _: ContinueStmt => continueTarget()
            case _: EmptyStmt => ()
            case _ => ()
        }
    }

    // 循环上下文栈
    private let breakStack = ArrayList<Int64>()
    private let continueStack = ArrayList<Int64>()

    private func breakTarget(): Unit {
        if (breakStack.size > 0) {
            jumpTo(breakStack[breakStack.size - 1])
        }
    }

    private func continueTarget(): Unit {
        if (continueStack.size > 0) {
            jumpTo(continueStack[continueStack.size - 1])
        }
    }

    private func genAssign(a: AssignStmt): Unit {
        let target = a.target
        match (scope.resolve(target.name)) {
            case Some(info) =>
                let isArrayTy = info.ty == TypeInfo.ArrayI || info.ty == TypeInfo.ArrayF
                if (isArrayTy && target.indices.size < info.declType.dims.size) {
                    // 对数组（或其子数组）赋值没有意义，语义阶段已报告
                    return
                }
                if (info.declType.dims.size == 0 && target.indices.size == 0) {
                    // 标量赋值
                    let v = genValueAs(a.value, info.declType.base)
                    emit(CopyInstr(Var(storageOf(target.name)), v))
                } else {
                    // 数组元素赋值
                    let addr = genLValAddr(target)
                    let v = genValueAs(a.value, info.declType.base)
                    emit(StoreInstr(addr, v))
                }
            case None => ()
        }
    }

    private func genIf(i: IfStmt): Unit {
        let thenLabel = newLabel()
        let elseLabel = newLabel()
        let endLabel = newLabel()
        let cond = genExpr(i.cond)
        // 条件为 0（假）时跳到 else，否则进入 then
        emit(BranchZeroInstr(cond, elseLabel))
        jumpTo(thenLabel)
        // then 块
        current.instrs.add(LabelInstr(thenLabel))
        genStmt(i.thenBranch)
        if (!current.terminated()) {
            jumpTo(endLabel)
        }
        // else 块
        current.instrs.add(LabelInstr(elseLabel))
        match (i.elseBranch) {
            case Some(s) => genStmt(s)
            case None => ()
        }
        if (!current.terminated()) {
            jumpTo(endLabel)
        }
        current.instrs.add(LabelInstr(endLabel))
    }

    private func genWhile(w: WhileStmt): Unit {
        let condLabel = newLabel()
        let bodyLabel = newLabel()
        let endLabel = newLabel()
        jumpTo(condLabel)
        current.instrs.add(LabelInstr(condLabel))
        let cond = genExpr(w.cond)
        emit(BranchZeroInstr(cond, endLabel))
        jumpTo(bodyLabel)
        current.instrs.add(LabelInstr(bodyLabel))
        breakStack.add(endLabel)
        continueStack.add(condLabel)
        genStmt(w.body)
        breakStack.remove(at: breakStack.size - 1)
        continueStack.remove(at: continueStack.size - 1)
        if (!current.terminated()) {
            jumpTo(condLabel)
        }
        current.instrs.add(LabelInstr(endLabel))
    }

    private func genReturn(r: ReturnStmt): Unit {
        match (r.value) {
            case Some(e) =>
                let v = genValueAs(e, retBase)
                emit(RetInstr(Some(v)))
            case None => emit(RetInstr(None))
        }
    }

    // ---------------- 表达式 ----------------

    private func genExpr(e: Expr): Operand {
        match (e) {
            case i: IntLit => return IntConst(i.value)
            case f: FloatLit => return FloatConst(f.value, f.text)
            case lv: LValExpr => return genLValValue(lv)
            case c: CallExpr => return genCall(c)
            case u: UnaryExpr => return genUnary(u)
            case b: BinaryExpr => return genBinary(b)
            case _ => return IntConst(0)
        }
    }

    // 生成表达式并按目标基础类型转换
    private func genValueAs(e: Expr, target: BaseType): Operand {
        let v = genExpr(e)
        if (target == BaseType.Void) {
            return v
        }
        let t = e.semType
        if (target == BaseType.Float) {
            if (t == TypeInfo.ScalarI || t == TypeInfo.ArrayI) {
                let dst = newTemp()
                emit(UnInstr(TacOp.IToF, dst, v))
                return dst
            }
            return v
        }
        // target == Int
        if (t == TypeInfo.ScalarF || t == TypeInfo.ArrayF) {
            let dst = newTemp()
            emit(UnInstr(TacOp.FToI, dst, v))
            return dst
        }
        return v
    }

    private func genUnary(u: UnaryExpr): Operand {
        let v = genExpr(u.operand)
        let isFloat = u.operand.semType == TypeInfo.ScalarF
        let dst = newTemp()
        match (u.op) {
            case UnaryOp.Plus => return v
            case UnaryOp.Neg =>
                emit(UnInstr(if (isFloat) { TacOp.FNeg } else { TacOp.Neg }, dst, v))
            case UnaryOp.Not =>
                emit(UnInstr(TacOp.Not, dst, v))
        }
        return dst
    }

    private func genBinary(b: BinaryExpr): Operand {
        if (b.op == BinOp.LogAnd) {
            return genShortAnd(b)
        }
        if (b.op == BinOp.LogOr) {
            return genShortOr(b)
        }
        let lt = b.lhs.semType
        let rt = b.rhs.semType
        let useFloat = (lt == TypeInfo.ScalarF || rt == TypeInfo.ScalarF) && !isIntOnlyOp(b.op)
        if (useFloat) {
            let a = genValueAs(b.lhs, BaseType.Float)
            let c = genValueAs(b.rhs, BaseType.Float)
            let dst = newTemp()
            emit(BinInstr(floatOp(b.op), dst, a, c))
            return dst
        }
        let a = genValueAs(b.lhs, BaseType.Int)
        let c = genValueAs(b.rhs, BaseType.Int)
        let dst = newTemp()
        emit(BinInstr(intOp(b.op), dst, a, c))
        return dst
    }

    // % 只适用于整数
    private func isIntOnlyOp(op: BinOp): Bool {
        return op == BinOp.Mod
    }

    private func floatOp(op: BinOp): TacOp {
        return match (op) {
            case BinOp.Add => TacOp.FAdd
            case BinOp.Sub => TacOp.FSub
            case BinOp.Mul => TacOp.FMul
            case BinOp.Div => TacOp.FDiv
            case BinOp.Lt => TacOp.FLt
            case BinOp.Gt => TacOp.FGt
            case BinOp.Le => TacOp.FLe
            case BinOp.Ge => TacOp.FGe
            case BinOp.Eq => TacOp.FEq
            case BinOp.Ne => TacOp.FNe
            case _ => TacOp.FAdd
        }
    }

    private func intOp(op: BinOp): TacOp {
        return match (op) {
            case BinOp.Add => TacOp.Add
            case BinOp.Sub => TacOp.Sub
            case BinOp.Mul => TacOp.Mul
            case BinOp.Div => TacOp.Div
            case BinOp.Mod => TacOp.Mod
            case BinOp.Lt => TacOp.Lt
            case BinOp.Gt => TacOp.Gt
            case BinOp.Le => TacOp.Le
            case BinOp.Ge => TacOp.Ge
            case BinOp.Eq => TacOp.Eq
            case BinOp.Ne => TacOp.Ne
            case _ => TacOp.Add
        }
    }

    // 短路与：t=0; if a==0 goto end; if b==0 goto end; t=1; end:
    private func genShortAnd(b: BinaryExpr): Operand {
        let dst = newTemp()
        let endLabel = newLabel()
        emit(CopyInstr(dst, IntConst(0)))
        let a = genExpr(b.lhs)
        emit(BranchZeroInstr(a, endLabel))
        let c = genExpr(b.rhs)
        emit(BranchZeroInstr(c, endLabel))
        emit(CopyInstr(dst, IntConst(1)))
        current.instrs.add(LabelInstr(endLabel))
        return dst
    }

    // 短路或：t=1; if a!=0 goto end; if b!=0 goto end; t=0; end:
    private func genShortOr(b: BinaryExpr): Operand {
        let dst = newTemp()
        let endLabel = newLabel()
        emit(CopyInstr(dst, IntConst(1)))
        let a = genExpr(b.lhs)
        emit(BranchNonZeroInstr(a, endLabel))
        let c = genExpr(b.rhs)
        emit(BranchNonZeroInstr(c, endLabel))
        emit(CopyInstr(dst, IntConst(0)))
        current.instrs.add(LabelInstr(endLabel))
        return dst
    }

    private func genCall(c: CallExpr): Operand {
        let signature = sigs.get(c.name)
        // 先求值全部实参（保持源程序的求值顺序），再依次发出 param 指令
        let argVals = ArrayList<Operand>()
        var i: Int64 = 0
        for (a in c.args) {
            var isArrayParam = false
            var paramBase = BaseType.Int
            match (signature) {
                case Some(sg) =>
                    if (i < sg.params.size) {
                        isArrayParam = sg.params[i].isArray
                        paramBase = sg.params[i].ty.base
                    }
                case None => ()
            }
            if (isArrayParam) {
                argVals.add(genArrayArg(a))
            } else {
                argVals.add(genValueAs(a, paramBase))
            }
            i = i + 1
        }
        for (v in argVals) {
            emit(ParamInstr(v))
        }
        let ret = match (signature) {
            case Some(sg) => sg.ret
            case None => TypeInfo.ScalarI
        }
        if (ret == TypeInfo.Void) {
            emit(CallInstr(None, c.name, c.args.size))
            return IntConst(0)
        }
        let dst = newTemp()
        emit(CallInstr(Some(dst), c.name, c.args.size))
        return dst
    }

    // 数组实参：返回其地址
    private func genArrayArg(a: Expr): Operand {
        match (a) {
            case lv: LValExpr => return genLValAddr(lv)
            case _ => return genExpr(a)
        }
    }

    // 生成左值的地址（用于数组元素或子数组）
    // 变量在 IR 中使用的存储名（被遮蔽时为其唯一别名）
    private func storageOf(name: String): String {
        match (scope.alias(name)) {
            case Some(u) => return u
            case None => return name
        }
    }

    private func genLValAddr(lv: LValExpr): Operand {
        let info = scope.resolve(lv.name)
        match (info) {
            case Some(d) =>
                var addr: Operand = Var(storageOf(lv.name))
                var k: Int64 = 0
                for (idx in lv.indices) {
                    // stride 为当前维度之后元素个数
                    let inner = subCount(d.declType.dims, k + 1)
                    let iv = genValueAs(idx, BaseType.Int)
                    let off = newTemp()
                    emit(BinInstr(TacOp.Mul, off, iv, IntConst(inner * 4)))
                    let next = newTemp()
                    emit(BinInstr(TacOp.Add, next, addr, off))
                    addr = next
                    k = k + 1
                }
                return addr
            case None => return Var(lv.name)
        }
    }

    // 生成左值的值
    private func genLValValue(lv: LValExpr): Operand {
        let info = scope.resolve(lv.name)
        match (info) {
            case Some(d) =>
                if (d.isConst && d.declType.dims.size == 0 && lv.indices.size == 0) {
                    match (d.constValue) {
                        case Some(ConstVal.IntVal(i)) => return IntConst(i)
                        case Some(ConstVal.FloatVal(f)) => return FloatConst(f, floatText(f))
                        case None => ()
                    }
                }
                if (d.declType.dims.size == 0) {
                    // 标量变量
                    return Var(storageOf(lv.name))
                }
                if (lv.indices.size < d.declType.dims.size) {
                    // 部分下标：结果是地址
                    return genLValAddr(lv)
                }
                // 完整下标：从地址读取
                let addr = genLValAddr(lv)
                let dst = newTemp()
                emit(LoadInstr(dst, addr))
                return dst
            case None => return Var(lv.name)
        }
    }
}

// 浮点数的文本表示（供 TAC 输出）
public func floatText(f: Float64): String {
    if (f == Float64(Int64(f)) && abs(f) < 1e15) {
        return "${Int64(f)}.0"
    }
    return "${f}"
}

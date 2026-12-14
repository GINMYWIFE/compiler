package sysyc

import std.collection.*
import std.deriving.*

/*
 * 语义分析。
 *  符号表用于记录程序中变量、常量和函数的信息，
    方便编译器检查变量是否声明、是否重复定义，以及函数调用是否合法。
 *  - 检查重复定义、未声明使用、常量可赋值性、函数参数个数与类型；
 *  - 检查 break/continue 只能在循环内、return 与函数返回类型匹配、void 函数值的使用；
 *  - 检查数组下标个数、非数组下标、数组维度的常量性；
 *  - 为每个表达式计算静态类型 TypeInfo，供 IR 生成直接使用。
 *
 * 诊断全部写入 DiagBag；即使存在错误也尽量继续分析以获得更多诊断。
 */

@Derive[Equatable]
public enum TypeInfo {
    | Void     //空
    | ScalarI  //int
    | ScalarF  //float
    // 数组（含指针形参）：base 为元素基础类型
    | ArrayI
    | ArrayF
}

//获取类型名称
public func typeInfoName(t: TypeInfo): String {
    return match (t) {
        case TypeInfo.Void => "void"
        case TypeInfo.ScalarI => "int"
        case TypeInfo.ScalarF => "float"
        case TypeInfo.ArrayI => "int[]"
        case TypeInfo.ArrayF => "float[]"
    }
}

//获取基础类型
public func typeInfoBase(t: TypeInfo): BaseType {
    return match (t) {
        case TypeInfo.Void => BaseType.Void
        case TypeInfo.ScalarI => BaseType.Int
        case TypeInfo.ScalarF => BaseType.Float
        case TypeInfo.ArrayI => BaseType.Int
        case TypeInfo.ArrayF => BaseType.Float
    }
}

//判断是否为数组
public func typeInfoIsArray(t: TypeInfo): Bool {
    return t == TypeInfo.ArrayI || t == TypeInfo.ArrayF
}

//判断是否为浮点类型。
public func typeInfoIsFloat(t: TypeInfo): Bool {
    return t == TypeInfo.ScalarF || t == TypeInfo.ArrayF
}

//根据基础类型生成标量类型。
public func scalarOf(base: BaseType): TypeInfo {
    return if (base == BaseType.Float) { TypeInfo.ScalarF } else { TypeInfo.ScalarI }
}

//根据基础类型生成数组类型。
public func arrayOf(base: BaseType): TypeInfo {
    return if (base == BaseType.Float) { TypeInfo.ArrayF } else { TypeInfo.ArrayI }
}

// 符号种类（变量、常量、函数）
@Derive[Equatable]
public enum SymbolKind {
    | Variable
    | Constant
    | Function
}

public class Symbol {
    public let name: String
    public let kind: SymbolKind
    public let ty: TypeInfo
    // 完整声明类型，包括数组维度
    public let declType: Type
    public let pos: Pos
    // 常量值（仅常量）
    public let constValue: Option<ConstVal>
    // 函数参数信息（仅函数）
    public let params: ArrayList<ParamInfo>
    public init(name: String, kind: SymbolKind, ty: TypeInfo, declType: Type, pos: Pos,
                constValue: Option<ConstVal>, params: ArrayList<ParamInfo>) {
        this.name = name
        this.kind = kind
        this.ty = ty
        this.declType = declType
        this.pos = pos
        this.constValue = constValue
        this.params = params
    }
    public static func variable(name: String, ty: TypeInfo, declType: Type, pos: Pos): Symbol {
        return Symbol(name, SymbolKind.Variable, ty, declType, pos, None, ArrayList<ParamInfo>())
    }
    public static func constant(name: String, ty: TypeInfo, declType: Type, pos: Pos, value: ConstVal): Symbol {
        return Symbol(name, SymbolKind.Constant, ty, declType, pos, Some(value), ArrayList<ParamInfo>())
    }
    public static func function(name: String, ret: TypeInfo, retType: Type, pos: Pos, params: ArrayList<ParamInfo>): Symbol {
        return Symbol(name, SymbolKind.Function, ret, retType, pos, None, params)
    }
}

//作用域管理
public class Scope {
    public let parent: Option<Scope>
    private let table: HashMap<String, Symbol>
    public init(parent: Option<Scope>) {
        this.parent = parent
        this.table = HashMap<String, Symbol>()
    }
    // 仅在本层查找
    public func local(name: String): Option<Symbol> {
        return table.get(name)
    }
    // 先查当前作用域，如果没有，就递归查找父作用域
    //程序存在全局变量和局部变量，需要支持嵌套作用域以及变量的逐层查找
    public func resolve(name: String): Option<Symbol> {
        let here = table.get(name)
        match (here) {
            case Some(s) => return Some(s)
            case None =>
                match (parent) {
                    case Some(p) => return p.resolve(name)
                    case None => return None
                }
        }
    }
    //如果当前作用域已经存在同名符号，就返回 false，否则插入符号并返回 true。
    public func define(sym: Symbol): Bool {
        if (table.contains(sym.name)) {
            return false
        }
        table[sym.name] = sym
        return true
    }
    // 覆盖已有的同名符号（用于函数签名补全）
    public func replace(sym: Symbol): Unit {
        table[sym.name] = sym
    }
}

// 语义分析结果：记录每个 LVal/表达式节点的静态类型，供 IR 生成使用
public class Analyzer {
    private let diags: DiagBag  //语义错误信息
    private let globalScope: Scope  //全局作用域
    public let consts: ConstEval    //常量表达式计算器
    private var scope: Scope        //当前作用域
    private var loopDepth: Int64 = 0  //记录当前循环嵌套深度
    private var currentRet: BaseType = BaseType.Int  //记录当前函数的返回类型
    private var currentFuncName: String = ""

    public init(diags: DiagBag) {
        this.diags = diags
        this.globalScope = Scope(None)
        this.scope = globalScope
        this.consts = ConstEval.empty()
        defineBuiltins()
    }

    //预先登记内置函数
    //程序调用 getint()、putint() 时，就可以直接在符号表中找到它们
    private func defineBuiltins(): Unit {
        builtin("getint", TypeInfo.ScalarI, Type.scalar(BaseType.Int), [])
        builtin("getch", TypeInfo.ScalarI, Type.scalar(BaseType.Int), [])
        builtin("getfloat", TypeInfo.ScalarF, Type.scalar(BaseType.Float), [])
        builtin("getarray", TypeInfo.ScalarI, Type.scalar(BaseType.Int), [ParamInfo("a", Type.array(BaseType.Int, ArrayList<Int64>([-1])), true)])
        builtin("getfarray", TypeInfo.ScalarI, Type.scalar(BaseType.Int), [ParamInfo("a", Type.array(BaseType.Float, ArrayList<Int64>([-1])), true)])
        builtin("putint", TypeInfo.Void, Type.scalar(BaseType.Void), [ParamInfo("a", Type.scalar(BaseType.Int), false)])
        builtin("putch", TypeInfo.Void, Type.scalar(BaseType.Void), [ParamInfo("a", Type.scalar(BaseType.Int), false)])
        builtin("putfloat", TypeInfo.Void, Type.scalar(BaseType.Void), [ParamInfo("a", Type.scalar(BaseType.Float), false)])
        builtin("putarray", TypeInfo.Void, Type.scalar(BaseType.Void), [
            ParamInfo("n", Type.scalar(BaseType.Int), false),
            ParamInfo("a", Type.array(BaseType.Int, ArrayList<Int64>([-1])), true)])
        builtin("putfarray", TypeInfo.Void, Type.scalar(BaseType.Void), [
            ParamInfo("n", Type.scalar(BaseType.Int), false),
            ParamInfo("a", Type.array(BaseType.Float, ArrayList<Int64>([-1])), true)])
    }

    private func builtin(name: String, ret: TypeInfo, retType: Type, params: Array<ParamInfo>) {
        let list = ArrayList<ParamInfo>(params)
        globalScope.define(Symbol.function(name, ret, retType, Pos(0, 0), list))
    }

    public func analyze(unit: CompUnit): Unit {
        //第一遍收集全局函数和变量信息，第二遍检查具体声明和函数体，解决函数先使用后定义的问题
        for (item in unit.items) {
            match (item) {
                case fd: FuncDef => //登记函数
                    if (!globalScope.define(Symbol.function(fd.name, funcRetInfo(fd.retType), Type.scalar(fd.retType), fd.pos, ArrayList<ParamInfo>()))) {
                        diags.sem(4, fd.pos, "redefined function \"${fd.name}\".")
                    }
                case vd: VarDeclNode =>  //检查全局变量重定义
                    for (d in vd.decl.defs) {
                        if (globalScope.local(d.name).isSome()) {
                            diags.sem(2, d.pos, "redefined variable \"${d.name}\".")
                        }
                    }
                case _ => ()
            }
        }
        // 第二遍：检查函数体与全局变量声明
        for (item in unit.items) {
            match (item) {
                case fd: FuncDef => checkFunc(fd)
                case vd: VarDeclNode => checkGlobalDecl(vd.decl)
                case _ => ()
            }
        }
    }

    private func funcRetInfo(ret: BaseType): TypeInfo {
        return match (ret) {
            case BaseType.Int => TypeInfo.ScalarI
            case BaseType.Float => TypeInfo.ScalarF
            case BaseType.Void => TypeInfo.Void
        }
    }

    private func checkGlobalDecl(decl: VarDecl): Unit {
        checkDecl(decl, true)
    }

    //检查变量和常量声明
    private func checkDecl(decl: VarDecl, isGlobal: Bool): Unit {
        for (d in decl.defs) {
            let dims = evalDims(d.dimExprs)
            let ty = Type.array(decl.base, dims)
            let info = if (dims.size > 0) { arrayOf(decl.base) } else { scalarOf(decl.base) }
            let declType = if (dims.size == 0) { Type.scalar(decl.base) } else { ty }
            if (decl.isConst) {
                var value: Option<ConstVal> = None
                match (d.initValue) {
                    case Some(ie: ExprInit) => value = consts.eval(ie.expr)
                    case Some(_) =>
                        diags.sem(13, d.pos, "const '${d.name}' must be initialized with a constant expression")
                    case None => ()
                }
                match (value) {
                    case Some(v) =>
                        if (!scope.define(Symbol.constant(d.name, info, declType, d.pos, v))) {
                            diags.sem(2, d.pos, "redefined variable \"${d.name}\".")
                        }
                        consts.bind(d.name, v)
                    case None =>
                        // 依然登记符号，避免后续连锁错误
                        if (!scope.define(Symbol.constant(d.name, info, declType, d.pos, ConstVal.IntVal(0)))) {
                            diags.sem(2, d.pos, "redefined variable \"${d.name}\".")
                        }
                }
                // 常量数组的初始化列表
                match (d.initValue) {
                    case Some(li: ListInit) => checkInitList(li, decl.base, dims, isGlobal)
                    case Some(ie: ExprInit) => checkExpr(ie.expr)
                    case _ => ()
                }
            } else {
                if (!scope.define(Symbol.variable(d.name, info, declType, d.pos))) {
                    diags.sem(2, d.pos, "redefined variable \"${d.name}\".")
                }
                match (d.initValue) {
                    case Some(li: ListInit) => checkInitList(li, decl.base, dims, isGlobal)
                    case Some(ie: ExprInit) => checkExpr(ie.expr)
                    case _ => ()
                }
            }
        }
    }

   //计算数组维度
    private func evalDims(dimExprs: ArrayList<Expr>): ArrayList<Int64> {
        let dims = ArrayList<Int64>()
        for (e in dimExprs) {
            let v = consts.eval(e) //计算数组维度表达式的常量值
            match (v) {
                case Some(ConstVal.IntVal(i)) =>
                    if (i <= 0) {
                        diags.sem(13, e.pos, "array dimension must be positive, got ${i}")
                        dims.add(1)
                    } else {
                        dims.add(i)
                    }
                case Some(_) =>
                    diags.sem(13, e.pos, "array dimension must be an integer constant")
                    dims.add(1)
                case None =>
                    diags.sem(13, e.pos, "array dimension must be a constant expression")
                    dims.add(1)
            }
        }
        return dims
    }
    
    //递归检查数组初始化列表
    private func checkInitList(li: ListInit, base: BaseType, dims: ArrayList<Int64>, isGlobal: Bool): Unit {
        for (it in li.items) {
            match (it) {
                case e: ExprInit => checkExpr(e.expr)
                case inner: ListInit => checkInitList(inner, base, dims, isGlobal)
                case _ => ()
            }
        }
    }

    // 函数检查
    //1. 设置当前函数返回类型。
    //2. 创建函数局部作用域。
    //3. 登记函数形参。
    //4. 更新全局符号表中的函数参数信息。
    //5. 检查函数体。
    //6. 恢复全局作用域。
    private func checkFunc(fd: FuncDef): Unit {
        currentRet = fd.retType
        currentFuncName = fd.name
        scope = Scope(Some(globalScope))
        consts.pushScope()
        loopDepth = 0
        // 形参
        let paramInfos = ArrayList<ParamInfo>()
        for (p in fd.params) {
            let dims = ArrayList<Int64>()
            if (p.isArray) {
                dims.add(-1)
                for (e in p.dimExprs) {
                    let v = consts.eval(e)
                    match (v) {
                        case Some(ConstVal.IntVal(i)) =>
                            if (i <= 0) {
                                diags.sem(13, e.pos, "array dimension must be positive")
                                dims.add(1)
                            } else {
                                dims.add(i)
                            }
                        case _ =>
                            diags.sem(13, e.pos, "array dimension must be a constant expression")
                            dims.add(1)
                    }
                }
            }
            let pty = if (p.isArray) { Type.array(p.ty.base, dims) } else { Type.scalar(p.ty.base) }
            let info = if (p.isArray) { arrayOf(p.ty.base) } else { scalarOf(p.ty.base) }
            if (!scope.define(Symbol.variable(p.name, info, pty, p.pos))) {
                diags.sem(2, p.pos, "redefined variable \"${p.name}\".")
            }
            paramInfos.add(ParamInfo(p.name, pty, p.isArray))
        }
        // 用带参数信息的符号替换第一遍登记的占位符号
        globalScope.replace(Symbol.function(fd.name, funcRetInfo(fd.retType), Type.scalar(fd.retType), fd.pos, paramInfos))
        checkBlock(fd.body)
        scope = globalScope
        consts.popScope()
    }

    //语句检查
    // 通过 match 判断语句类型，然后分别检查。
    private func checkBlock(b: BlockStmt): Unit {
        scope = Scope(Some(scope))
        for (item in b.items) {
            match (item) {
                case d: DeclItem =>
                    match (d.decl) {
                        case vd: VarDeclNode => checkDecl(vd.decl, false)
                        case _: FuncDef => diags.sem(13, d.pos, "function definition is not allowed inside a block")
                        case _ => ()
                    }
                case s: StmtItem => checkStmt(s.stmt)
                case _ => ()
            }
        }
        match (scope.parent) {
            case Some(p) => scope = p
            case None => ()
        }
    }

    private func checkStmt(s: Stmt): Unit {
        match (s) {
            case b: BlockStmt => checkBlock(b)
            case e: ExprStmt => checkExpr(e.expr)
            case a: AssignStmt =>
                let t = checkLVal(a.target)
                if (isConstLVal(a.target)) {
                    diags.sem(13, a.target.pos, "cannot modify constant \"${a.target.name}\".")
                }
                let v = checkExpr(a.value)
                if (t != TypeInfo.Void && v != TypeInfo.Void) {
                    if (typeInfoIsArray(t) != typeInfoIsArray(v)) {
                        diags.sem(12, a.pos, "invalid assignment: ${typeInfoName(t)} = ${typeInfoName(v)}.")
                    }
                }
            case i: IfStmt =>
                checkCond(i.cond)
                checkStmt(i.thenBranch)
                match (i.elseBranch) {
                    case Some(s2) => checkStmt(s2)
                    case None => ()
                }
            case w: WhileStmt =>
                checkCond(w.cond)
                loopDepth = loopDepth + 1
                checkStmt(w.body)
                loopDepth = loopDepth - 1
            case br: BreakStmt =>
                if (loopDepth == 0) {
                    //如果循环深度为 0，说明当前不在循环中，使用 break 就会报错。
                    diags.sem(13, br.pos, "break statement outside of loop.")
                }
            case co: ContinueStmt =>
                if (loopDepth == 0) {
                    diags.sem(13, co.pos, "continue statement outside of loop.")
                }
            case r: ReturnStmt =>
                match (r.value) {
                    case Some(e) =>
                        let t = checkExpr(e)
                        if (currentRet == BaseType.Void) {
                            diags.sem(10, r.pos, "void function returns a value.")
                        } else if (typeInfoIsArray(t)) {
                            diags.sem(10, r.pos, "function \"${currentFuncName}\" returns an array.")
                        } else if (t == TypeInfo.Void) {
                            diags.sem(10, r.pos, "return value has void type.")
                        }
                    case None =>
                        if (currentRet != BaseType.Void) {
                            diags.sem(10, r.pos, "non-void function \"${currentFuncName}\" must return a value.")
                        }
                }
            case _: EmptyStmt => ()
            case _ => ()
        }
    }

    private func checkCond(e: Expr): Unit {
        let t = checkExpr(e)
        if (typeInfoIsArray(t)) {
            diags.sem(13, e.pos, "condition must be a scalar, got ${typeInfoName(t)}")
        }
    }

    private func isConstLVal(lv: LValExpr): Bool {
        if (lv.indices.size > 0) {
            return false
        }
        return match (scope.resolve(lv.name)) {
            case Some(s) => s.kind == SymbolKind.Constant
            case None => false
        }
    }

    // 表达式检查
    //检查变量引用
    private func checkLVal(lv: LValExpr): TypeInfo {
        let sym = scope.resolve(lv.name)
        match (sym) {
            case Some(s) =>
                match (s.kind) {
                    case SymbolKind.Function =>
                        diags.sem(6, lv.pos, "function \"${lv.name}\" used as variable.")
                        return TypeInfo.ScalarI
                    case _ => ()
                }
                for (idx in lv.indices) {
                    let it = checkExpr(idx)
                    if (it == TypeInfo.ScalarF || it == TypeInfo.ArrayF) {
                        diags.sem(7, idx.pos, "\"${describeExpr(idx)}\" is not an integer.")
                    } else if (typeInfoIsArray(it)) {
                        diags.sem(7, idx.pos, "array index is not an integer.")
                    }
                }
                if (typeInfoIsArray(s.ty)) {
                    if (lv.indices.size >= s.declType.dims.size) {
                        // 完整下标：结果为标量
                        let t = scalarOf(s.declType.base)
                            return t
                    }
                    return s.ty
                }
                if (lv.indices.size > 0) {
                    diags.sem(8, lv.pos, "variable \"${lv.name}\" is not an array.")
                }
                return s.ty
            case None =>
                diags.sem(1, lv.pos, "undefined variable \"${lv.name}\".")
                return TypeInfo.ScalarI
        }
    }

    //检查表达式并计算表达式类型
    public func checkExpr(e: Expr): TypeInfo {
        let t = match (e) {
            case i: IntLit => TypeInfo.ScalarI
            case f: FloatLit => TypeInfo.ScalarF
            case lv: LValExpr => checkLVal(lv)
            case c: CallExpr => checkCall(c)
            case u: UnaryExpr =>
                let ot = checkExpr(u.operand)
                if (ot == TypeInfo.Void) {
                    diags.sem(11, u.pos, "void value used as operand.")
                } else if (typeInfoIsArray(ot)) {
                    diags.sem(11, u.pos, "invalid operand type ${typeInfoName(ot)}.")
                }
                match (u.op) {
                    case UnaryOp.Not => TypeInfo.ScalarI
                    case _ => if (ot == TypeInfo.ScalarF) { TypeInfo.ScalarF } else { TypeInfo.ScalarI }
                }
            case b: BinaryExpr =>
                let lt = checkExpr(b.lhs)
                let rt = checkExpr(b.rhs)
                if (lt == TypeInfo.Void || rt == TypeInfo.Void) {
                    diags.sem(11, b.pos, "void value used as operand.")
                } else if (typeInfoIsArray(lt) || typeInfoIsArray(rt)) {
                    diags.sem(11, b.pos, "invalid operand type for operator '${binOpText(b.op)}'.")
                }
                let isCmp = match (b.op) {
                    case BinOp.Lt | BinOp.Gt | BinOp.Le | BinOp.Ge | BinOp.Eq | BinOp.Ne | BinOp.LogAnd | BinOp.LogOr => true
                    case _ => false
                }
                if (isCmp) {
                    TypeInfo.ScalarI
                } else if (lt == TypeInfo.ScalarF || rt == TypeInfo.ScalarF) {
                    TypeInfo.ScalarF
                } else {
                    TypeInfo.ScalarI
                }
            case _ => TypeInfo.ScalarI
        }
        e.semType = t
        return t
    }
    
    //函数调用检查
    //1. 函数是否已经声明。
    //2. 调用对象是否真的是函数。
    //3. 实际参数数量是否正确。
    //4. 实际参数类型是否匹配。
    private func checkCall(c: CallExpr): TypeInfo {
        let argTypes = ArrayList<TypeInfo>()
        for (a in c.args) {
            argTypes.add(checkExpr(a))
        }
        let sym = scope.resolve(c.name)
        match (sym) {
            case Some(s) =>
                if (s.kind != SymbolKind.Function) {
                    diags.sem(5, c.pos, "variable \"${c.name}\" is not a function.")
                    return TypeInfo.ScalarI
                }
                if (s.params.size != c.args.size) {
                    let need = s.params.size
                    let what = if (need == 1) { "only need one argument" } else { "need ${need} arguments" }
                    diags.sem(9, c.pos, "function \"${c.name}\" ${what}.")
                } else {
                    var i: Int64 = 0
                    while (i < s.params.size) {
                        let p = s.params[i]
                        let a = argTypes[i]
                        let wantArray = p.isArray
                        if (wantArray != typeInfoIsArray(a)) {
                            diags.sem(9, c.args[i].pos, "argument ${i + 1} of \"${c.name}\" expects ${if (wantArray) { "an array" } else { "a scalar" }}, got ${typeInfoName(a)}.")
                        } else if (wantArray) {
                            if (typeInfoBase(a) != p.ty.base) {
                                diags.sem(9, c.args[i].pos, "argument ${i + 1} of \"${c.name}\" has mismatched type.")
                            }
                        }
                        i = i + 1
                    }
                }
                return s.ty
            case None =>
                diags.sem(3, c.pos, "undefined function \"${c.name}\".")
                return TypeInfo.ScalarI
        }
    }
}

//将运算符枚举转换成字符串 BinOp.Add => "+"（用于诊断信息）
public func binOpText(op: BinOp): String {
    return match (op) {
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
}

// 表达式的简要文本（用于诊断信息）
public func describeExpr(e: Expr): String {
    return match (e) {
        case i: IntLit => "${i.value}"
        case f: FloatLit => f.text
        case lv: LValExpr => lv.name
        case u: UnaryExpr => match (u.op) {
            case UnaryOp.Plus => "+${describeExpr(u.operand)}"
            case UnaryOp.Neg => "-${describeExpr(u.operand)}"
            case UnaryOp.Not => "!${describeExpr(u.operand)}"
        }
        case b: BinaryExpr => "${describeExpr(b.lhs)} ${binOpText(b.op)} ${describeExpr(b.rhs)}"
        case c: CallExpr => "${c.name}(...)"
        case _ => "<expr>"
    }
}

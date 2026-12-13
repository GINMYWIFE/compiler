package sysyc

import std.collection.*
import std.env.*
import std.fs.*

/*
 * 编译器入口。
 *
 * 用法：
 *   sysyc <源文件> [选项]
 *   sysyc -e <表达式>       仅对表达式做常量求值（调试用）
 *
 * 选项：
 *   --tokens   输出词法分析结果
 *   --ast      输出抽象语法树
 *   --tac      输出三地址码中间表示
 *   --run      用 TAC 解释器直接执行程序
 *   --opt      对 TAC 运行优化 pass（常量折叠/传播、死代码删除、窥孔）
 *   -o <文件>  把输出写入文件（默认打印到标准输出）
 *
 * 退出码：0 表示成功；1 表示词法/语法/语义错误。
 */

class Options {
    var input: String = ""
    var mode: String = "tac"
    var output: String = ""
    var exprText: String = ""
    var optimize: Bool = false
}

main(): Unit {
    exit(Int64(entry()))
}

// 返回进程退出码：0 成功；1 词法/语法/语义错误；--run 时为被解释程序的返回值
func entry(): Int64 {
    let args = getCommandLine()
    let opts = Options()
    var i: Int64 = 1
    while (i < args.size) {
        let a = args[i]
        if (a == "--tokens") {
            opts.mode = "tokens"
        } else if (a == "--ast") {
            opts.mode = "ast"
        } else if (a == "--tac") {
            opts.mode = "tac"
        } else if (a == "--run") {
            opts.mode = "run"
        } else if (a == "--opt") {
            opts.optimize = true
        } else if (a == "-o") {
            i = i + 1
            if (i < args.size) {
                opts.output = args[i]
            }
        } else if (a == "-e") {
            i = i + 1
            if (i < args.size) {
                opts.exprText = args[i]
            }
            opts.mode = "expr"
        } else if (a.startsWith("--")) {
            eprintln("unknown option '${a}'")
            return 1
        } else if (opts.input == "") {
            opts.input = a
        } else {
            eprintln("unexpected argument '${a}'")
            return 1
        }
        i = i + 1
    }

    if (opts.mode == "expr") {
        return runExpr(opts.exprText)
    }

    if (opts.input == "") {
        eprintln("usage: sysyc <source.sy> [--tokens|--ast|--tac] [-o output]")
        return 1
    }

    let source: String
    try {
        source = String.fromUtf8(File.readFrom(opts.input))
    } catch (e: Exception) {
        eprintln("cannot read '${opts.input}': ${e.message}")
        return 1
    }

    let diags = DiagBag()

    // 1. 词法分析
    let lexer = Lexer(source, opts.input, diags)
    let tokens = lexer.tokenize()

    if (opts.mode == "tokens") {
        let sb = StringBuilder()
        for (t in tokens) {
            sb.append("${t.pos.line}:${t.pos.col}\t${tokKindName(t.kind)}\t${t.text}\n")
        }
        return finish(sb.toString(), opts.output, diags)
    }

    // 已存在词法错误时不再做语法分析（错误恢复没有意义），只输出词法诊断
    let lexErr = diags.hasError()
    // 2. 语法分析
    let parser = Parser(tokens, diags)
    let unit = if (lexErr) { CompUnit(ArrayList<Decl>()) } else { parser.parseCompUnit() }

    if (opts.mode == "ast") {
        return finish(unit.dump() + "\n", opts.output, diags)
    }

    // 已存在词法/语法错误时不再做语义分析与 IR 生成，避免连锁误报
    if (diags.hasError()) {
        diags.printAll()
        return 1
    }

    // 3. 语义分析
    let analyzer = Analyzer(diags)
    analyzer.analyze(unit)

    // 4. 中间代码生成
    let gen = IrGen(diags)
    var program = gen.generate(unit)

    if (diags.hasError()) {
        diags.printAll()
        return 1
    }

    // 4.5 选做：可选的 TAC 优化（--opt）
    if (opts.optimize) {
        let optimizer = Optimizer()
        let procs = ArrayList<Proc>()
        for (p in program.procs) {
            procs.add(optimizer.optimize(p))
        }
        program = TacProgram(procs, program.globals)
    }

    // 5. --run：用 TAC 解释器执行，并与 C 参考语义对照
    if (opts.mode == "run") {
        let vm = TacVM(program, getStdIn())
        vm.run()
        print(vm.output())
        return vm.exitStatus()
    }

    return finish(program.render(), opts.output, diags)
}

func finish(text: String, output: String, diags: DiagBag): Int64 {
    // 有错误时只输出诊断，不输出（可能不完整的）结果
    if (diags.hasError()) {
        diags.printAll()
        return 1
    }
    diags.printAll()
    if (output != "") {
        try {
            File.writeTo(output, text.toArray())
        } catch (e: Exception) {
            eprintln("cannot write '${output}': ${e.message}")
            return 1
        }
    } else {
        print(text)
    }
    return 0
}

// 对单个表达式做常量求值（试验/演示用）
func runExpr(text: String): Int64 {
    let diags = DiagBag()
    let tokens = Lexer(text, "<expr>", diags).tokenize()
    let parser = Parser(tokens, diags)
    let e = parser.parseExp()
    if (diags.hasError()) {
        diags.printAll()
        return 1
    }
    let ce = ConstEval.empty()
    match (ce.eval(e)) {
        case Some(ConstVal.IntVal(v)) => println("${v}")
        case Some(ConstVal.FloatVal(v)) => println("${v}")
        case None =>
            eprintln("expression is not a compile-time constant")
            return 1
    }
    return 0
}

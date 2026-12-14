package sysyc

import std.collection.*

/*
 * 统一诊断信息。
 *
 * 输出格式遵循任务书附录 8.1：
 *   Error type <N> at Line <行号>: <说明>
 * 其中 N 为错误的课程分类编号：
 *   A        词法错误（任务 4.2）
 *   B        语法错误（任务 4.3）
 *   1 - 13   语义错误（任务 4.4，类别见任务书表 21）
 *
 * 所有诊断由 DiagBag 收集：同一条诊断（编号、行号、说明都相同）只保留一次，
 * 避免错误恢复时同一原因引发重复诊断。诊断输出到标准错误流。
 *
 * 错误处理策略（与任务书附录 8 一致）：
 *  - 词法错误：报告后跳过该字符继续扫描，但在语法分析前停止（有词法错误时不再报语法错误）；
 *  - 语法错误：报告位置后丢弃记号直到同步点（';'、'}' 或文件结束），可继续发现后续错误；
 *  - 语义错误：继续分析以尽可能多地报告独立错误，但只要有错误就不输出 IR、不执行程序。
 */

/*
Pos { line, col }：源位置（行号从 1 开始）
Diag { code, pos, message }：code 为 "A"/"B" 或 "1"–"13"
DiagBag：items + seen（用 render() 全文做 key 去重）
*/
public struct Pos {
    public let line: Int64
    public let col: Int64
    public init(line: Int64, col: Int64) {
        this.line = line
        this.col = col
    }
    public func toString(): String {
        return "${line}:${col}"
    }
}

public class Diag {
    public let code: String
    public let pos: Pos
    public let message: String
    public init(code: String, pos: Pos, message: String) {
        this.code = code
        this.pos = pos
        this.message = message
    }
    public func render(): String {
        return "Error type ${code} at Line ${pos.line}: ${message}"
    }
}

public class DiagBag {
    private let items = ArrayList<Diag>()
    private let seen = HashMap<String, Bool>()

    public init() {}

    // 词法错误（类型 A）
    public func lex(pos: Pos, message: String): Unit {
        add(Diag("A", pos, message))
    }

    // 语法错误（类型 B）
    public func syn(pos: Pos, message: String): Unit {
        add(Diag("B", pos, message))
    }

    // 语义错误（类型 1-13）
    public func sem(kind: Int64, pos: Pos, message: String): Unit {
        add(Diag("${kind}", pos, message))
    }

    private func add(d: Diag): Unit {
        let key = d.render()
        if (seen.contains(key)) {
            return
        }
        seen[key] = true
        items.add(d)
    }

    public func hasError(): Bool {
        return items.size > 0
    }

    public func count(): Int64 {
        return items.size
    }

    public func all(): ArrayList<Diag> {
        return items
    }

    // 逐行输出：Error type <N> at Line <L>: <说明>
    public func printAll(): Unit {
        for (d in items) {
            eprintln(d.render())
        }
    }
}

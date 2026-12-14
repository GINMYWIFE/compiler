# 演示 4.2/4.3/4.4 报告中的 T1-T7 起步检查程序。
# 用法（任意目录）：powershell -NoProfile -File tools\run_t_tests.ps1
# 4.2 看词法单元，4.3 看 AST（t7 应报语法错误），4.4 看 TAC / 诊断 / 执行结果。
# 注意：通过 cmd /c 调用编译器，使 stderr 作为纯文本返回，而不是 PowerShell 的 NativeCommandError。
$ErrorActionPreference = 'Continue'
# 无论从哪个目录运行，都切到 code 目录（脚本所在 tools 的上一级）
Set-Location (Split-Path -Parent $PSScriptRoot)

function Invoke-Sysyc($file, $argLine) {
    $line = "build\sysyc.exe `"$file`" $argLine 2>&1"
    $text = (cmd /c $line) | Out-String
    $code = $LASTEXITCODE
    return @(($text -replace "`r", '').TrimEnd(), $code)
}

function Show($name, $file, $argLine) {
    Write-Output "===== $name ($file) ====="
    $r = Invoke-Sysyc $file $argLine
    if ($r[0]) { Write-Output $r[0] }
    Write-Output "----- exit=$($r[1]) -----"
}

Write-Output '########## 4.2 lexer (--tokens, first 10 lines) ##########'
foreach ($f in (Get-ChildItem tests\lex42\*.sy | Sort-Object Name)) {
    Write-Output "===== $($f.BaseName) ====="
    $r = Invoke-Sysyc $f.FullName '--tokens'
    ($r[0] -split "`n" | Select-Object -First 10) | ForEach-Object { $_ }
    Write-Output "----- exit=$($r[1]) -----"
}

Write-Output '########## 4.3 parser (--ast) ##########'
foreach ($f in (Get-ChildItem tests\syn43\*.sy | Sort-Object Name)) {
    Show $f.BaseName $f.FullName '--ast'
}

Write-Output '########## 4.4 semantic + IR (--tac) ##########'
foreach ($f in (Get-ChildItem tests\ir44\*.sy | Sort-Object Name)) {
    Show $f.BaseName $f.FullName '--tac'
}

Write-Output '########## 4.4 execution of valid programs (--run) ##########'
foreach ($f in @('tests\ir44\t2_global_zero.sy', 'tests\ir44\t5_if_join.sy', 'tests\ir44\t8_fact_run.sy')) {
    $r = Invoke-Sysyc $f '--run'
    Write-Output "$f : exit=$($r[1]) out=[$($r[0])]"
}

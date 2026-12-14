#将 SysY 编译器与 C reference实现进行比较，PKU提供的示例程序。
#仅使用 ASCII 字符：通过模式搜索定位中文路径，而不是直接写入中文字符。

$ErrorActionPreference = 'Continue'

# 无论从哪个目录运行，都切到 code 目录（脚本所在 tools 的上一级）
Set-Location (Split-Path -Parent $PSScriptRoot)
$sylibH = (Get-ChildItem -Path .. -Recurse -Filter sylib.h | Select-Object -First 1).FullName
$sylibC = (Get-ChildItem -Path .. -Recurse -Filter sylib-mini.c | Select-Object -First 1).FullName
if (-not $sylibH -or -not $sylibC) { Write-Output 'sylib not found'; exit 1 }

New-Item -ItemType Directory -Force -Path build\pku | Out-Null
$pass = 0; $fail = 0
foreach ($f in (Get-ChildItem tests\pku\*.sy | Sort-Object Name)) {
    $n = $f.BaseName; $exe = "build\pku\$n.exe"
    gcc -std=c11 -O0 -include $sylibH -x c $f.FullName $sylibC -o $exe 2>$null
    if ($LASTEXITCODE -ne 0) { Write-Output "$n  C-BUILD-FAIL"; $fail++; continue }
    $refOut = ((& $exe 2>&1 | Out-String) -replace "`r", '')
    $refExit = $LASTEXITCODE
    $myOut = ((.\build\sysyc.exe $f.FullName --run 2>&1 | Out-String) -replace "`r", '')
    $myExit = $LASTEXITCODE
    if ($refOut -eq $myOut -and $refExit -eq $myExit) {
        $pass++
    } else {
        $fail++
        Write-Output ("{0}  FAIL`n   ref : exit={1} out=[{2}]`n   mine: exit={3} out=[{4}]" -f $n, $refExit, ($refOut.TrimEnd() -replace "`n", '\n'), $myExit, ($myOut.TrimEnd() -replace "`n", '\n'))
    }
}
Write-Output "PKU samples: passed $pass, failed $fail"

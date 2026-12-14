# Same-output regression: every sample must behave identically with and without --opt.
$ErrorActionPreference = 'Continue'
# 无论从哪个目录运行，都切到 code 目录（脚本所在 tools 的上一级）
Set-Location (Split-Path -Parent $PSScriptRoot)
$pass = 0; $fail = 0
foreach ($f in ((Get-ChildItem tests\pku\*.sy) + (Get-ChildItem tests\opt\*.sy))) {
    $noOpt = ((.\build\sysyc.exe $f.FullName --run 2>&1 | Out-String) -replace "`r", '')
    $noExit = $LASTEXITCODE
    $opt = ((.\build\sysyc.exe $f.FullName --run --opt 2>&1 | Out-String) -replace "`r", '')
    $optExit = $LASTEXITCODE
    if ($noOpt -eq $opt -and $noExit -eq $optExit) {
        $pass++
    } else {
        $fail++
        Write-Output ("{0}  MISMATCH`n   no-opt: exit={1} out=[{2}]`n   opt   : exit={3} out=[{4}]" -f $f.BaseName, $noExit, ($noOpt.TrimEnd() -replace "`n", '\n'), $optExit, ($opt.TrimEnd() -replace "`n", '\n'))
    }
}
Write-Output "optimization equivalence: passed $pass, failed $fail"

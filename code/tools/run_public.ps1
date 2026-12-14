# Regression for the ten public student testcases (expected stdout + exit code).
# Arguments (`.in` file, `.out` file) are fed exactly as the testbench expects.
$ErrorActionPreference = 'Continue'
# 无论从哪个目录运行，都切到 code 目录（脚本所在 tools 的上一级）
Set-Location (Split-Path -Parent $PSScriptRoot)
$dir = (Get-ChildItem -Path .. -Recurse -Directory -Filter student | Where-Object { $_.Parent.Name -eq 'testcases' } | Select-Object -First 1).FullName
$cases = @('factorial', 'sum_array', 'max_min', 'getint_demo', 'float_array', 'short_circuit', 'global_zero', 'conversion', 'io_numbers', 'const_break')
$pass = 0
foreach ($n in $cases) {
    $sy = Join-Path $dir "$n.sy"
    $in = Join-Path $dir "$n.in"
    $exp = ((Get-Content (Join-Path $dir "$n.out") -Raw) -replace "`r", '').TrimEnd()
    $expExit = if (Test-Path (Join-Path $dir "$n.exit")) { [int]((Get-Content (Join-Path $dir "$n.exit") -Raw).Trim()) } else { 0 }
    $got = if (Test-Path $in) {
        ((Get-Content $in -Raw | .\build\sysyc.exe $sy --run 2>&1 | Out-String) -replace "`r", '').TrimEnd()
    } else {
        ((.\build\sysyc.exe $sy --run 2>&1 | Out-String) -replace "`r", '').TrimEnd()
    }
    $gotExit = $LASTEXITCODE
    if ($exp -eq $got -and ($expExit -band 255) -eq ($gotExit -band 255)) {
        $pass++
    } else {
        Write-Output "$n FAIL expected=[$exp] ($expExit) got=[$got] ($gotExit)"
    }
}
Write-Output "public testcases: passed $pass / $($cases.Count)"

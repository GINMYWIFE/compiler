$ErrorActionPreference = "Continue"
# 无论从哪个目录运行，都切到 code 目录（脚本所在 tools 的上一级）
Set-Location (Split-Path -Parent $PSScriptRoot)
foreach ($f in (Get-ChildItem tests\err\*.sy | Sort-Object Name)) {
    $o = (cmd /c "build\sysyc.exe `"$($f.FullName)`" --tac 2>&1")
    Write-Output "$($f.BaseName): $o"
}

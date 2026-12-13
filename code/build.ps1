# 构建并打包 SysY 编译器（仓颉实现）。
# 用法：powershell -File build.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$src = Join-Path $root 'cj\src'
$out = Join-Path $root 'build'
New-Item -ItemType Directory -Force -Path $out | Out-Null
$files = Get-ChildItem -Path $src -Filter *.cj | ForEach-Object { $_.FullName }
$exe = Join-Path $out 'sysyc.exe'
$env:CJ_MAIN = 'main.cj'
& cjc $files -o $exe
if ($LASTEXITCODE -ne 0) {
    exit $LASTEXITCODE
}
Write-Output "built $exe"

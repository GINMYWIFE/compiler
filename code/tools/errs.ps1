$ErrorActionPreference = "Continue"
foreach ($f in (Get-ChildItem tests\err\*.sy | Sort-Object Name)) {
    $o = (cmd /c "build\sysyc.exe `"$($f.FullName)`" --tac 2>&1")
    Write-Output "$($f.BaseName): $o"
}

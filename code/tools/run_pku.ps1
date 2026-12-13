# Compare the SysY compiler against the C reference for the PKU sample programs.
# ASCII only: Chinese paths are located by pattern search instead of literals.
$ErrorActionPreference = 'Continue'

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

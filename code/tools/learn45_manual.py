from pathlib import Path
import subprocess

exe = Path('build/learn45-reference.exe')
ok_all = True
for x in (0, 5, -5, 100):
    q = subprocess.run([str(exe)], input=f'{x}\n'.encode(), capture_output=True)
    expected = f'{x + 12}\n'
    actual = q.stdout.decode()
    ok = q.returncode == 0 and actual == expected
    ok_all = ok_all and ok
    print(f'input={x}: expected={expected!r} actual={actual!r} pass={ok}')
print('all passed (after CRLF normalization):', ok_all)

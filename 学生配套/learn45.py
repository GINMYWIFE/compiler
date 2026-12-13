from pathlib import Path
import json, os, shlex, subprocess
r = Path(__file__).resolve().parent
b = r / 'build'
b.mkdir(exist_ok=True)
exe = b / 'learn45-reference'
cc = shlex.split(os.environ.get('CC', 'cc'))
subprocess.run(cc + ['-std=c11', '-O0', '-Wall', '-Wextra', '-include', str(r/'sylib.h'), '-x', 'c', str(r/'共同分析45/source.sy'), str(r/'sylib-mini.c'), '-o', str(exe)], check=True)
results = []
for x in (0, 5, -5, 100):
    q = subprocess.run([str(exe)], input=f'{x}\n'.encode(), capture_output=True, timeout=3)
    expected = f'{x+12}\n'
    ok = q.returncode == 0 and q.stdout.decode() == expected
    results.append(dict(input=x, expected=expected, actual=q.stdout.decode(), passed=ok))
    print(f'input={x}: {"PASS" if ok else "FAIL"}')
(b/'learn45-check.json').write_text(json.dumps(results, ensure_ascii=False, indent=2))
if not all(v['passed'] for v in results):
    raise SystemExit(1)
print('仅核验本机C参考程序；未执行TAC、RV64汇编或学生编译器。')

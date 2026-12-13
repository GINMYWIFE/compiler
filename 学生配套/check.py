from pathlib import Path
import subprocess,json,os,shlex
r=Path(__file__).resolve().parent
b=r/'build';b.mkdir(exist_ok=True)
cc=shlex.split(os.environ.get('CC','cc'))
results=[]
for c in json.loads((r/'cases.json').read_text()):
 p=r/'testbench/testcases/student'/c['name'];exe=b/c['name']
 subprocess.run(cc+['-std=c11','-O0','-Wall','-Wextra','-include',str(r/'sylib.h'),'-x','c',str(p.with_suffix('.sy')),str(r/'sylib-mini.c'),'-o',str(exe)],check=True)
 q=subprocess.run([str(exe)],input=p.with_suffix('.in').read_bytes(),capture_output=True,timeout=3)
 ok=q.stdout==p.with_suffix('.out').read_bytes() and q.returncode==c['exit']
 results.append(dict(name=c['name'],passed=ok,exit=q.returncode,stdout=q.stdout.decode()))
 print(c['name'], 'PASS' if ok else 'FAIL')
(b/'reference-check.json').write_text(json.dumps(results,ensure_ascii=False,indent=2))
if not all(c['passed'] for c in results):raise SystemExit(1)

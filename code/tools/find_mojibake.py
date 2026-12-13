import pathlib, sys, unicodedata
root = pathlib.Path(sys.argv[1])
out = []
for p in sorted(root.rglob('*.cj')):
    lines = p.read_text(encoding='utf-8').split('\n')
    for i, l in enumerate(lines):
        non_ascii = [ch for ch in l if ord(ch) > 127]
        if not non_ascii:
            continue
        # 常见乱码特征：出现 GBK 二级字/私用区字符，或包含 '锛' '銆' 等
        suspicious = any(0xE000 <= ord(ch) <= 0xF8FF for ch in non_ascii) or any(ch in l for ch in '锛銆鎶琛椤姣')
        if suspicious:
            out.append(f"{p.name}:{i+1}: {l}")
pathlib.Path(sys.argv[2]).write_text('\n'.join(out), encoding='utf-8')
print(f'{len(out)} suspicious lines written')

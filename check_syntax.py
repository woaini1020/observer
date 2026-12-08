import os, re

ROOT = r"C:\Users\a2450\Documents\deepseek-harness\default-workspace\tipa\observer\Observer"

ok = True
rows = []
for cur, _dirs, files in os.walk(ROOT):
    for f in sorted(files):
        if not f.endswith('.swift'):
            continue
        path = os.path.join(cur, f)
        s = open(path, encoding='utf-8').read()
        s2 = re.sub(r'//.*', '', s)
        s2 = re.sub(r'/\*.*?\*/', '', s2, flags=re.S)
        s2 = re.sub(r'"(?:\\.|[^"\\])*"', '""', s2)
        c = {ch: s2.count(ch) for ch in '{}()[]'}
        good = c['{'] == c['}'] and c['('] == c[')'] and c['['] == c[']']
        rel = os.path.relpath(path, ROOT)
        rows.append((rel, len(s.splitlines()), c, good))
        ok = ok and good

for rel, lines, c, good in rows:
    print(f"{rel:34} lines={lines:4} {{{c['{']}/{c['}']}}} ({c['(']}/{c[')']}) "
          f"[{c['[']}/{c[']']}] {'OK' if good else 'MISMATCH'}")
print(f"\n{len(rows)} 个 Swift 文件 · {'全部括号平衡' if ok else '存在不平衡，需检查'}")

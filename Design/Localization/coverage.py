import json, os, re, sys, glob
root = "/Users/niuyanbo/Documents/Developer/SimpleLedger/SimpleLedger"
dd = sys.argv[1]  # DerivedData path of a fresh simulator build; usage: coverage.py <dd> [summary|all|<file suffix>]
extracted = {}  # file -> set(lines)
for f in glob.glob(dd + "/Build/Intermediates.noindex/SimpleLedger.build/Debug-iphonesimulator/SimpleLedger.build/Objects-normal/arm64/*.stringsdata"):
    d = json.load(open(f))
    s = d["source"]
    for t in d["tables"].values():
        for e in t:
            extracted.setdefault(s, set()).add(e["location"]["startingLine"])
lit = re.compile(r'"((?:[^"\\]|\\.)*)"')
han = re.compile(r'[一-鿿]')
skip_dirs = ("DebugSupport",)
out = {}
for dp, _, fs in os.walk(root):
    if any(s in dp for s in skip_dirs): continue
    for fn in fs:
        if not fn.endswith(".swift"): continue
        p = os.path.join(dp, fn)
        lines = open(p).read().split("\n")
        inml = False
        for i, line in enumerate(lines, 1):
            st = line.strip()
            if '"""' in st:
                inml = not inml if st.count('"""') == 1 else inml
                continue
            if inml or st.startswith("//") or st.startswith("///"): continue
            code = line.split(" //")[0]
            for m in lit.finditer(code):
                if han.search(m.group(1)) and i not in extracted.get(p, set()):
                    out.setdefault(os.path.relpath(p, root), []).append((i, m.group(1)[:60]))
mode = sys.argv[2] if len(sys.argv) > 2 else "summary"
tot = 0
for k in sorted(out, key=lambda k: -len(out[k])):
    tot += len(out[k])
    if mode == "summary": print(len(out[k]), k)
    elif mode == "all" or k.endswith(mode):
        for i, s in out[k]: print(f"{k}:{i}: {s}")
print("TOTAL not extracted:", tot)

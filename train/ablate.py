import sys, os, re, csv, glob, numpy as np, openpyxl
B, R = sys.argv[1], sys.argv[2]
def load(lang):
    b = open(f'{R}/lib/lang/data/vectors/{lang}.bin','rb').read()
    nl = b.index(b'\n'); _, dim, n, scale = b[:nl].decode().split(); dim, n, scale = int(dim), int(n), float(scale)
    end = b.index(b'\n\n', nl+1); words = b[nl+1:end].decode('utf-8').split('\n')
    m = (np.frombuffer(b[end+2:end+2+n*dim], dtype=np.uint8).astype(np.float32).reshape(n, dim) - 128) / scale
    return words, m
stop = {}
for lang in ('de','en'):
    t = open(f'{R}/lib/lang/data/classes/{lang}.txt', encoding='utf-8').read()
    sec = {}; cur = None
    for line in t.split('\n'):
        if line.startswith('['): cur = line.strip('[]'); sec[cur] = ''
        elif cur and not line.startswith('#'): sec[cur] += ' ' + line
    stop[lang] = set(x.strip() for k in ('function','pronoun') for x in sec[k].split(',') if ' ' not in x.strip())
words = {l: load(l) for l in ('en','de')}
# targets
wb = openpyxl.load_workbook(f'{B}/norms/glasgow.xlsx', read_only=True)
rows = list(wb.worksheets[0].iter_rows(values_only=True))[2:]
tg = {'arousal': {str(r[0]).lower(): float(r[2]) for r in rows if r[0]}, 'valence': {str(r[0]).lower(): float(r[5]) for r in rows if r[0]},
      'concreteness': {str(r[0]).lower(): float(r[11]) for r in rows if r[0]}}
def docs(pattern, n=None):
    fs = sorted(glob.glob(pattern))
    if n: fs = fs[::max(1, len(fs)//n)][:n]
    return [open(f, encoding='utf-8').read() for f in fs]
sets = {'ref-de': ('de', docs(f'{B}/ref/de/*.md', 120)), 'rom': ('de', docs(f'{B}/romantasy-src/repo/book-1/deliverables/book/chapters/*.md') + docs(f'{B}/romantasy-src/overnight/book-1/deliverables/book/chapters/*.md'))}
tok = re.compile(r"[^\W\d_]+(?:'[^\W\d_]+)?")
def speed(text, lang, idx, M):
    ws = [w.lower() for w in tok.findall(text)]
    ps = [ws[i:i+250] for i in range(0, len(ws), 250)]
    vs = []
    for p in ps:
        ids = [idx[w] for w in p if w in idx and w not in stop[lang] and len(w) >= 3]
        if not ids: continue
        v = M[ids].sum(0); v /= np.linalg.norm(v) + 1e-9; vs.append(v)
    st = [1 - float(a @ b) for a, b in zip(vs, vs[1:])]
    return np.mean(st) if st else np.nan
def auc(a, b):
    a = [x for x in a if x == x]; b = [x for x in b if x == x]
    return np.mean([1 if x > y else .5 if x == y else 0 for x in a for y in b])
print('dims vocab | rating r (val aro conc) | speed AUC ref>rom | MB for 8 langs (int8)')
for dims in (64, 32, 16):
    for vocab in (40000, 20000, 10000):
        out = []
        sub = {}
        for l, (w, m) in words.items():
            m2 = m[:vocab, :dims]
            m2 = m2 - m2.mean(0); m2 = m2 / (np.linalg.norm(m2, axis=1, keepdims=True) + 1e-9)
            sub[l] = ({x: i for i, x in enumerate(w[:vocab])}, m2)
        idx, M = sub['en']
        rs = []
        for name in ('valence', 'arousal', 'concreteness'):
            ws = [x for x in tg[name] if x in idx]
            X = np.hstack([M[[idx[x] for x in ws]], np.ones((len(ws), 1))]); y = np.array([tg[name][x] for x in ws])
            perm = np.random.default_rng(1).permutation(len(ws)); pred = np.zeros(len(ws))
            for f in np.array_split(perm, 5):
                tr = np.setdiff1d(perm, f); A = X[tr]
                w_ = np.linalg.solve(A.T @ A + np.eye(A.shape[1]), A.T @ y[tr]); pred[f] = X[f] @ w_
            rs.append(np.corrcoef(pred, y)[0, 1])
        sp = {k: [speed(t, l, *sub[l]) for t in ds] for k, (l, ds) in sets.items()}
        mb = 8 * vocab * (dims + 9) / 1e6
        print(f'{dims:4} {vocab:6} | {rs[0]:.2f} {rs[1]:.2f} {rs[2]:.2f} | {auc(sp["ref-de"], sp["rom"]):.2f} | {mb:.1f}')

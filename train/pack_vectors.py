# Packs fastText aligned vectors (CC BY-SA 3.0) for lfm: each language's words that are in its
# wordfreq list (up to 20,000, in frequency order), projected to 64 dimensions by one PCA fitted on
# all languages together (so the shared space stays shared), unit length, quantized to bytes 1..255.
import sys, os, numpy as np
src, out, freq = sys.argv[1], sys.argv[2], sys.argv[3]
langs = ['en','de','fr','es','it','pt','nl','pl']
DIM, MAXW = 64, 20000
def freq_words(l):
    ws=[]
    for line in open(os.path.join(freq, l+'.txt'), encoding='utf-8'):
        if line.startswith('#'): continue
        cb, rest = line.rstrip('\n').split('\t'); ws += rest.split(' ')
    return ws
data = {}
for l in langs:
    vec = {}
    for i, line in enumerate(open(os.path.join(src, 'raw-'+l+'.vec'), encoding='utf-8', errors='replace')):
        if i == 0: continue
        parts = line.rstrip(' \n').split(' ')
        if len(parts) != 301: continue
        w = parts[0]
        if w not in vec: vec[w] = parts[1:]
    words = [w for w in freq_words(l) if w in vec][:MAXW]
    m = np.array([[float(x) for x in vec[w]] for w in words], dtype=np.float32)
    data[l] = (words, m)
    print(l, len(words), 'of', len(freq_words(l)), 'freq words have vectors', file=sys.stderr)
rng = np.random.default_rng(7)
pool = np.concatenate([m[rng.choice(len(m), min(8000, len(m)), replace=False)] for _, m in data.values()])
mean = pool.mean(0)
_, s, vt = np.linalg.svd(pool - mean, full_matrices=False)
proj = vt[:DIM].T
print('variance kept', (s[:DIM]**2).sum() / (s**2).sum(), file=sys.stderr)
reduced = {l: (w, (m - mean) @ proj) for l, (w, m) in data.items()}
# Each language centred on its own mean: removes the direction every word of a language shares,
# which otherwise makes all its words look alike (and differs per language).
for l in reduced:
    w, r = reduced[l]; r = r - r.mean(0); r /= np.linalg.norm(r, axis=1, keepdims=True) + 1e-9; reduced[l] = (w, r)
allv = np.concatenate([r for _, r in reduced.values()])
scale = 127.0 / np.percentile(np.abs(allv), 99.9)
os.makedirs(out, exist_ok=True)
for l, (w, r) in reduced.items():
    q = (np.clip(np.round(r * scale), -127, 127) + 128).astype(np.uint8)
    assert q.min() >= 1
    with open(os.path.join(out, l + '.bin'), 'wb') as f:
        f.write(('LFMV1 %d %d %.6f\n' % (DIM, len(w), scale)).encode())
        f.write(('\n'.join(w) + '\n\n').encode('utf-8'))
        f.write(q.tobytes())
    print(l, os.path.getsize(os.path.join(out, l + '.bin')), 'bytes', file=sys.stderr)
# A check: cosine of a few translation pairs in the reduced space.
def v(l, word):
    w, r = reduced[l]; return r[w.index(word)] if word in w else None
for a, b in [(('en','house'),('de','haus')), (('en','dog'),('de','hund')), (('en','house'),('de','hund')), (('en','love'),('fr','amour'))]:
    x, y = v(*a), v(*b)
    if x is not None and y is not None: print(a, b, float(x @ y), file=sys.stderr)

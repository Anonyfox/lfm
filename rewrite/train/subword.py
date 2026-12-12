# Distils word vectors into hashed character n-grams (fastText style): a word's vector is the mean
# of its n-gram buckets. Trained on 80% of a language's words, tested on the 20% it never saw.
import sys, zlib, numpy as np
R, lang, NB, DIM = sys.argv[1], sys.argv[2], int(sys.argv[3]), 64
b = open(f'{R}/lib/lang/data/vectors/{lang}.bin','rb').read()
nl = b.index(b'\n'); _, dim, n, scale = b[:nl].decode().split(); n, scale = int(n), float(scale)
end = b.index(b'\n\n', nl+1); words = b[nl+1:end].decode().split('\n')
Y = (np.frombuffer(b[end+2:end+2+n*64], dtype=np.uint8).astype(np.float32).reshape(n, 64) - 128) / scale
def grams(w):
    s = '<' + w + '>'
    g = [s] + [s[i:i+k] for k in (3, 4, 5) for i in range(len(s) - k + 1)]
    return [zlib.crc32(x.encode()) % NB for x in g]
ids = [grams(w) for w in words]
rng = np.random.default_rng(3); perm = rng.permutation(n); test = set(perm[: n // 5].tolist())
train = [i for i in range(n) if i not in test]
E = np.zeros((NB, DIM), np.float32)
lr = 0.5
for ep in range(30):
    rng.shuffle(train)
    for s in range(0, len(train), 512):
        batch = train[s:s+512]
        for i in batch:
            g = ids[i]; pred = E[g].mean(0); grad = pred - Y[i]
            np.subtract.at(E, g, lr * grad / len(g))
    lr *= 0.9
def vec(i): return E[ids[i]].mean(0)
def cos(a, b): return float(a @ b / (np.linalg.norm(a) * np.linalg.norm(b) + 1e-9))
tr = np.mean([cos(vec(i), Y[i]) for i in train[:3000]])
te = [cos(vec(i), Y[i]) for i in test]
print(f'{lang} buckets={NB}: train cos {tr:.3f}, unseen words cos mean {np.mean(te):.3f}, median {np.median(te):.3f}, share > 0.5: {np.mean(np.array(te) > 0.5):.2f}; size int8 {NB*DIM/1e6:.1f} MB')
# do ratings survive? valence weights applied to predicted vs true vectors on unseen words
import re
txt=open(f'{R}/lib/lang/norms_weights.ml').read()
blk=txt[txt.index('"valence"'):]
blk=blk[blk.index('[|')+2:blk.index('|]')]
W=np.array([float(x) for x in re.split(r'[;\s]+',blk) if x])
tl = list(test)[:3000]
pv = np.array([np.append(vec(i), 1) @ W for i in tl]); tv = np.array([np.append(Y[i], 1) @ W for i in tl])
print(f'  valence from subwords vs from the word vector, unseen words: r = {np.corrcoef(pv, tv)[0,1]:.3f}')

# Cuts Gutenberg texts into chapter-sized samples (~3,000 words, from paragraph to paragraph), at
# most 8 per book, spread evenly, so no book outweighs another.
import os, re, sys
src, out, ids = sys.argv[1], sys.argv[2], sys.argv[3:]
os.makedirs(out, exist_ok=True)
for i in ids:
    p = f'{src}/pg{i}.txt'
    if not os.path.exists(p): continue
    t = open(p, encoding='utf-8', errors='replace').read()
    a = t.find('*** START OF'); a = t.find('\n', a) if a >= 0 else 0
    b = t.find('*** END OF'); b = b if b >= 0 else len(t)
    paras = [re.sub(r'\s+', ' ', x).strip() for x in re.split(r'\n\s*\n', t[a:b].replace('\r', ''))]
    paras = [x.replace('_', '') for x in paras if len(x.split()) >= 4 and not x.isupper()]
    chunks, cur, n = [], [], 0
    for x in paras[20:]:
        cur.append(x); n += len(x.split())
        if n >= 3000: chunks.append(cur); cur, n = [], 0
    if not chunks: continue
    step = max(1, len(chunks) / 8)
    keep = sorted({int(k * step) for k in range(min(8, len(chunks)))})
    for k in keep:
        open(f'{out}/pg{i}-{k:03}.md', 'w').write('\n\n'.join(chunks[k]))

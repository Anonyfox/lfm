# Samples public-domain fiction from the Gutenberg catalog for the reader model's reference:
# authors born 1860 or later, one book per author, deterministic.
import csv, re, random, sys
cat, lang, n, exclude = sys.argv[1], sys.argv[2], int(sys.argv[3]), set(sys.argv[4].split(','))
rows = list(csv.DictReader(open(cat)))
pick, authors = [], set()
cands = []
for r in rows:
    if r['Language'] != lang or r['Type'] != 'Text' or r['Text#'] in exclude: continue
    subj = (r['Subjects'] + ' ' + r['Bookshelves']).lower()
    if 'fiction' not in subj and 'roman' not in r['Title'].lower() and 'novel' not in subj: continue
    if any(x in subj for x in ('poetry', 'drama', 'juvenile', 'essays', 'history', 'biography')): continue
    m = re.search(r'(\d{4})-(\d{4})', r['Authors'])
    if not m or int(m.group(1)) < 1860: continue
    a = r['Authors'].split(';')[0].strip()
    cands.append((r['Text#'], a))
random.Random(7).shuffle(cands)
for tid, a in cands:
    if a in authors: continue
    authors.add(a); pick.append(tid)
    if len(pick) >= n: break
print(' '.join(pick))

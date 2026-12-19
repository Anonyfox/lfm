import sys, math, collections, itertools
rows=[l.rstrip('\n').split('\t') for l in open(sys.argv[1])]
M={"wps":0,"echo":10,"speed":14,"contrast":6,"temporal":7,"restating":9,"swing":16,"arousal":18}
def data(lang,group):
    out=[]
    for r in rows:
        if r[0]==lang and r[1]==group:
            out.append((r[2].split('-')[0], list(map(float,r[3:]))))
    return out
def pct(vals,q):
    a=sorted(x for x in vals if not math.isnan(x)); 
    return a[min(len(a)-1,max(0,int(q*len(a))))]
def bands(ref,q):
    return {m:(pct([v[i] for _,v in ref],q),pct([v[i] for _,v in ref],1-q)) for m,i in M.items()}
def nout(v,b,dirs):
    c=0
    for m,i in M.items():
        x=v[i]
        if math.isnan(x) or m not in dirs: continue
        lo,hi=b[m]; d=dirs[m]
        if d in('low','both') and x<lo: c+=1
        elif d in('high','both') and x>hi: c+=1
    return c
D1={"wps":"both","echo":"low","speed":"low","contrast":"low","temporal":"high","restating":"high","swing":"low","arousal":"low"}
D2=dict(D1,wps="low")
D3={k:v for k,v in D2.items() if k not in("contrast","temporal")}
groups=[g for g in sys.argv[2:]]
for lang in ('de','en'):
    ref=data(lang,'ref'); held=data(lang,'heldout-human')
    tests={g:data(lang,g) for g in groups if data(lang,g)}
    books=sorted(set(b for b,_ in ref))
    print(f"== {lang}: {len(ref)} ref samples / {len(books)} books, held-out {len(held)}")
    for dirs_name,dirs in (("all8",D1),("wps-low",D2),("no-conn",D3)):
        for q in (0.05,0.025,0.01):
            bfull=bands(ref,q)
            # leave one book out
            cvb={}
            for bk in books:
                bb=bands([x for x in ref if x[0]!=bk],q)
                cvb[bk]=bb
            for k in (2,3,4):
                far_cv=sum(sum(1 for b,v in ref if b==bk and nout(v,cvb[bk],dirs)>=k)/sum(1 for b,_ in ref if b==bk) for bk in books)/len(books)
                worst=max(books,key=lambda bk:sum(1 for b,v in ref if b==bk and nout(v,cvb[bk],dirs)>=k)/sum(1 for b,_ in ref if b==bk))
                wrate=sum(1 for b,v in ref if b==worst and nout(v,cvb[worst],dirs)>=k)/sum(1 for b,_ in ref if b==worst)
                far_h=sum(1 for _,v in held if nout(v,bfull,dirs)>=k)/max(1,len(held))
                rec=' '.join(f"{g}={sum(1 for _,v in T if nout(v,bfull,dirs)>=k)/len(T):.2f}" for g,T in tests.items())
                print(f"{dirs_name:8} q={q:<5} k={k}: FAR cv {far_cv:.3f} (worst book {wrate:.2f})  held-out {far_h:.3f} | {rec}")

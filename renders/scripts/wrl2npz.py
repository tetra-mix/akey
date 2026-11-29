import re, sys, numpy as np
src = open(sys.argv[1]).read()
groups = {}
for s in re.finditer(r'Shape \{ geometry IndexedFaceSet\s*\{.*?coordIndex \[([^\]]*)\]\s*coord Coordinate \{ point \[([^\]]*)\]\s*\}\s*\}\s*appearance Appearance\s*\{\s*material\s*(?:Material\s*\{\s*diffuseColor ([\d.e-]+) ([\d.e-]+) ([\d.e-]+)|USE (\S+?)\s*\})', src, re.S):
    I = [int(x) for x in re.split(r'[\s,]+', s.group(1).strip()) if x]
    P = np.array([float(x) for x in re.split(r'[\s,]+', s.group(2).strip()) if x]).reshape(-1,3) * 2.54
    col = tuple(round(float(s.group(k)),3) for k in (3,4,5)) if s.group(3) else {'PIN-01':(0.824,0.82,0.781),'PIN-02':(0.859,0.738,0.496)}.get(s.group(6),(0.5,0.5,0.5))
    F=[];cur=[]
    for i in I:
        if i==-1:
            for k in range(1,len(cur)-1): F.append((cur[0],cur[k],cur[k+1]))
            cur=[]
        else: cur.append(i)
    g = groups.setdefault(col, [[],[],0])
    g[0].append(P); g[1].append(np.array(F,dtype=int).reshape(-1,3)+g[2]); g[2]+=len(P)
out={}
for i,(col,(Ps,Fs,_)) in enumerate(sorted(groups.items(), key=lambda kv:-kv[1][2])):
    P=np.vstack(Ps);F=np.vstack(Fs)
    out[f'g{i}__v']=P;out[f'g{i}__f']=F;out[f'g{i}__c']=np.array(col)
    print(f'g{i}',col,len(F),P.min(0).round(2),P.max(0).round(2))
np.savez(sys.argv[2],**out)

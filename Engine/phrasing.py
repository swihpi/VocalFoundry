"""Frame-aligned phrase plans shared by guide synthesis and MIDI composition."""
import re
def syllables(word):
    groups=re.findall(r'[aeiouyà-öø-ÿăâî]+',word.lower())
    return max(1,len(groups)-int(word.lower().endswith('e') and not word.lower().endswith('le')))
def phrases(part,start,stop,bpm):
    lines=[re.findall(r"[\w’']+",s) for s in part['lyrics'].splitlines() if s.strip() and not s.strip().startswith('[')]
    lines=[x for x in lines if x]
    if not lines:return
    beat=60/part.get('tempo',bpm)
    sizes=[sum(syllables(w) for w in line)+2 for line in lines]
    units=sum(sizes)
    cursor=start
    weak=set('a i the and to with my you that we was were at in of for on'.split())
    for i,words in enumerate(lines):
        end=cursor+(stop-cursor)*sizes[i]/units
        if i==len(lines)-1:end=stop
        else:
            snap=start+round((end-start)/beat)*beat
            if abs(snap-end)<.35*beat and cursor+beat<snap<stop-beat:end=snap
        weights=[syllables(w)*(.72 if w.lower() in weak else 1.12) for w in words]
        weights[-1]+=1.4
        step=(end-cursor-min(.47*beat,(end-cursor)*.12))/sum(weights)
        t=cursor
        for j,(word,weight) in enumerate(zip(words,weights)):
            count=syllables(word)
            yield word,t,t+step*weight,i,j,len(words),count
            t+=step*weight
        units-=sizes[i]
        cursor=end

def overlaps(note,lo,hi):
    return note['start']<hi and note['end']>lo

def preserve(r,notes):
    old=r.get('protectedNotes',[])
    bounds=[(z['start'],r['sections'][i+1]['start'] if i+1<len(r['sections']) else r['duration'])
            for i,z in enumerate(r['sections']) if z['locked'] or z.get('melodyLocked')]
    keep=[n for n in old if any(overlaps(n,*b) for b in bounds)]
    forbidden=bounds+[(n['start'],n['end']) for n in keep]
    return sorted(keep+[n for n in notes if not any(overlaps(n,*b) for b in forbidden)],key=lambda n:n['start'])

def compose(r,scale,names):
    notes=[]
    center=57 if r.get('register')=='Male' else 65
    for i,z in enumerate(r['sections']):
        if z['instrumental'] or z['locked'] or z.get('melodyLocked'):continue
        end=r['sections'][i+1]['start'] if i+1<len(r['sections']) else r['duration']
        local=scale
        if z.get('tonality'):
            rootName,quality=z['tonality'].split()
            intervals=(0,2,4,5,7,9,11) if quality=='major' else (0,2,3,5,7,8,10)
            local=[n for n in range(12,115) if (n-names.index(rootName))%12 in intervals]
        chorus='chorus' in z['name'].lower()
        last=center
        for word,t,h,line,j,total,count in phrases(z,z['start'],end,r['bpm']):
            for k in range(min(count,max(1,int((h-t)/.18)))):
                num=min(count,max(1,int((h-t)/.18)))
                at=t+k*(h-t)/num
                chord=next((c['name'] for c in reversed(r['chords']) if c['time']<=at),z.get('tonality',r['key']).split()[0])
                root=names.index(chord.rstrip('m')) if chord.rstrip('m') in names else names.index(z.get('tonality',r['key']).split()[0])
                triad=(0,3 if chord.endswith('m') else 4,7)
                contour=(0,2,4,2,0,-1,2,0) if not chorus else (4,7,5,4,2,5,4,2)
                aim=center+contour[(j+r['seed']%3+line%2)%8]
                final=j==total-1 and k==num-1
                def score(n):
                    rank=(n-root)%12
                    stress=final or j==0 or abs((at-z['start'])*z.get('tempo',r['bpm'])/60-round((at-z['start'])*z.get('tempo',r['bpm'])/60))<.17
                    return (abs(n-aim)+.47*abs(n-last)+max(0,abs(n-last)-5)*2+
                            (0 if rank in triad else (8 if stress else 1.6))+
                            (1.4 if n==last and not final else 0)+(2 if final and rank!=0 else 0))
                last=min([n for n in local if center-7<=n<=center+9],key=score)
                notes.append(dict(start=at,end=at+.96*(h-t)/num,pitch=last))
    return preserve(r,notes)

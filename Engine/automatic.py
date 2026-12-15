"""Non-destructive, section-aware vocal production. No remote services."""
import sys
from pathlib import Path
import numpy as np
from phrasing import word_plan
import production
S=44100

def request(r,i,z,a,b,attempt):
    person=r['cast'][str(i)]
    settings=dict(r,op='generate',index=i,role='A' if i==1 else 'B',
        begin=a/S,end=b/S,register=person['gender'],tags=person['tags']+', clear intelligible singing, immediate vocal entry, upfront solo vocal',
        seed=(r['seed']+attempt*37+(0 if i==1 else 76))%1000000000,
        strength=[r['strength'],.44,.72,.53][attempt],key=z.get('tonality',r['key']),
        bpm=z.get('tempo',r['bpm']),meter=z.get('beats',r['meter']))
    if person.get('anchor'):settings['anchor']=person['anchor']
    if i==3:settings.update(guide='',notes=[])
    if attempt:
        settings['tags']+=', connected phrasing, precise consonants, sing every line'
    if attempt==3 and r.get('repairWindow'):
        # Shorter cue with only the neighbouring lyric lines for the final repair pass.
        lo,hi,text=r['repairWindow']
        part=dict(z,start=lo,lyrics=text)
        parts=[part]
        if hi<r['duration']:parts.append(dict(part,start=hi,instrumental=True,lyrics=''))
        settings.update(begin=lo,end=hi,sections=parts,strength=.63)
    return settings

def emit(stage,detail,part=0,total=1):
    print('VF|%s|%s|%d|%d'%(stage,detail.replace('|',' ').replace('\n',' '),part,total),flush=True)

def lines(z,a,b,bpm):
    from phrasing import phrases
    groups={}
    for word,t,h,j,*_ in phrases(z,a/S,b/S,bpm):
        groups.setdefault(j,[]).append((word.lower(),round(t*S),round(h*S)))
    return list(groups.values())

def activity(segment):
    block=S//50
    frames=segment[:len(segment)//block*block].reshape(-1,block,2)
    if not len(frames):return 0.
    return float(np.mean(np.mean(frames**2,axis=(1,2))>.009**2))

def gaps(y,groups):
    result=[]
    for group in groups:
        a,b=group[0][1],group[-1][2]
        if b-a<.25*S:continue
        middle=y[a:b]
        silent=activity(middle)<.21
        early=len(group)>=4 and activity(y[b-round((b-a)*.35):b])<.055
        if silent or early:result.append((group,'gap' if silent else 'ending'))
    return result

def overlaps(a,b,locks):
    return any(a<round(h*S) and b>round(l*S) for l,h in locks)

def splice(y,a,b,clip):
    length=min(b-a,len(clip))
    if length<=0:return
    t=np.arange(length)
    fade=np.clip(np.minimum(t,t[::-1])/(.018*S),0,1)[:,None]
    y[a:a+length]+=fade*(clip[:length]-y[a:a+length])

def donor(y,group,allgroups):
    words=[v[0] for v in group]
    if len(words)<3:return None
    for other in allgroups:
        for j in range(len(other)-len(words)+1):
            hit=other[j:j+len(words)]
            if [v[0] for v in hit]!=words or hit[0][1]==group[0][1]:continue
            a=max(0,hit[0][1]-round(.045*S));b=min(len(y),hit[-1][2]+round(.25*S))
            if b-a>(group[-1][2]-group[0][1])*1.15:continue
            if activity(y[a:b])>.50 and activity(y[hit[-1][1]:hit[-1][2]])>.32:
                return y[a:b].copy()
    return None

def assess(y,groups,source,engine,tonality):
    missing=gaps(y,groups)
    active=activity(y)
    if active<.06:return 1000.,missing
    notes=engine.pitchNotes(y)
    scale=engine.scale(tonality)
    off=sum(n['end']-n['start'] for n in notes if n['end']-n['start']>.3 and min(abs(p-n['pitch']) for p in scale)>.42)
    coverage=sum(n['end']-n['start'] for n in notes)/(len(y)/S)
    a=y[::10].mean(1);b=source[::10].mean(1)
    bleed=abs(float(np.dot(a,b)))/max(1e-8,float(np.linalg.norm(a)*np.linalg.norm(b)))
    return (len(missing)*8+max(0,.42-coverage)*15+off*.4+bleed*4+max(0,bleed-.45)*40+max(0,active-.94)*12),missing

def local_map(groups,offset):
    return [[(w,a-offset,b-offset) for w,a,b in group] for group in groups]

def finish_audio(clip,key,engine,referenceLevel,allow_pitch=True):
    # Only small sustained deviations near a scale degree are pulled toward it.
    notes=engine.pitchNotes(clip)
    scale=engine.scale(key)
    changed=0
    if allow_pitch:
        for n in notes:
            deviation=min(abs(n['pitch']-k) for k in scale)
            if n['end']-n['start']<.38 or not .20<deviation<.43:continue
            a=max(0,round(n['start']*S));b=min(len(clip),round(n['end']*S))
            try:
                tuned=engine.transform(clip[a:b],dict(key=key,chords=[],tune=.46),0,'Tune')
                if np.isfinite(tuned).all() and .7*clip[a:b].std()<tuned.std()<1.25*clip[a:b].std():
                    splice(clip,a,b,tuned);changed+=1
            except (ValueError,RuntimeError):continue
    level=float(clip.std())
    gain=np.clip(referenceLevel/max(level,1e-6),.80,1.25) if level>.005 else 1.
    clip*=min(float(gain),.91/max(.001,float(np.max(abs(clip)))))
    return changed

def chart(engine,y,r):
    times,m=engine.pitches(y)
    notes=engine.pitchNotes(y)
    labels=[]
    for _,z,a,b in engine.spans(r):
        if z['instrumental'] or z['singer'] not in (r['role'],'Both'):continue
        for word,_,t,h,_ in word_plan(z,a/S,b/S,r['bpm']):
            labels.append(dict(text=word,time=t,end=h))
    risks=[]
    for n in notes:
        z=next((part for _,part,a,b in engine.spans(r) if a<=n['start']*S<b),{})
        if n['end']-n['start']>.28 and min(abs(p-n['pitch']) for p in engine.scale(z.get('tonality',r['key'])))>.40:risks.append(n)
    return dict(notes=notes,risks=risks,curve=[dict(time=float(t),pitch=float(p)) for t,p in zip(times[::3],m[::3])],words=labels)

def voiced_bounds(y):
    step=S//100
    frames=y[:len(y)//step*step].reshape(-1,step,2)
    if not len(frames):return 0,0
    rms=frames.std(axis=(1,2))
    hits=np.flatnonzero(rms>max(.014,.11*float(rms.max())))
    if not len(hits):return 0,0
    return max(0,(hits[0]-3)*step),min(len(y),(hits[-1]+5)*step)

def combine_prefix(clip,pool,group):
    # A late entry can leave room for a clear attack from an otherwise incomplete take.
    first,last=voiced_bounds(clip)
    if len(group)<6 or first<.59*S or not last:return clip,False
    expected=group[1][2]-group[0][1]
    for alt in pool:
        a,b=voiced_bounds(alt)
        if b>len(clip)*.64 or b-a<expected*1.6:continue
        n=min(expected,first+len(clip)-last-int(.08*S))
        if n<.45*S or a+n>b:continue
        dest=np.zeros_like(clip)
        start=max(0,first-n-int(.06*S))
        splice(dest,start,start+n,alt[a:a+n])
        at=start+n+int(.045*S)
        splice(dest,at,len(clip),clip[first:last])
        return dest,True
    return clip,False

def repair_pairs(best,choices,groups):
    # At a stanza break a late preceding line can occupy most of the next line.
    # Preserve its release and fit the next two lines between natural pauses.
    for j in range(1,len(groups)-1):
        g=groups[j]
        if not gaps(best,[g]):continue
        l=g[0][1];h=groups[j+1][-1][2]
        length=h-l
        if activity(best[l:h])>.55:continue
        pool=[y for _,y,_ in choices if not gaps(y,groups[j:j+2])]
        if not pool:continue
        other=max(pool,key=lambda y:activity(y[l:h]))
        if activity(other[l:h])<.7:continue
        # Find the trailing breath by looking for at least 250 ms of silence.
        block=S//20
        rms=best[l:l+(length//block)*block].reshape(-1,block,2).std((1,2))
        if len(rms)<5:continue
        quiet=np.flatnonzero(np.convolve((rms<.014).astype(int),np.ones(5),mode='valid')>=5)
        active=np.flatnonzero(rms[:len(rms)//3]>.025)
        if len(active)>5:quiet=quiet[quiet>active[-1]]
        if not len(quiet):continue
        left=l+int(quiet[0]+1)*block
        if left-l>.36*length:continue
        start,stop=voiced_bounds(other[l:h])
        right=left+stop-start
        if right>len(best):continue
        if right>h:
            if j+2>=len(groups):continue
            tail=[y for _,y,_ in choices if not gaps(y,groups[j+2:]) and activity(y[h:right])<.32]
            if not tail:continue
            end=groups[-1][-1][2]
            follow=max(tail,key=lambda y:activity(y[right:end]))
            splice(best,right,len(best),follow[right:])
        splice(best,left,right,other[l+start:l+stop])
        if right<h:splice(best,right,h,np.zeros_like(best[right:h]))
        yield left,right

def run(r,engine,render=None):
    render=render or engine.entry
    emit('Plan','Reading arrangement and checking protected audio')
    source=engine.audio(r['files'][0])
    production.resources(len(source)/S)
    sections=list(engine.spans(r))
    roles=[(i,role,z,a,min(len(source),b)) for i,role in ((1,'A'),(3,'B')) for _,z,a,b in sections
           if not z['instrumental'] and z['singer'] in (role,'Both')]
    if not roles:raise ValueError('All sections are instrumental. Enable singing in Analyse first.')
    if any(not z['lyrics'].strip() and not z.get('locked') for _,_,z,_,_ in roles):
        raise ValueError('Finish the lyrics or mark empty sections instrumental in Analyse.')
    locks=r.get('protectedRanges',[])
    protect=r.get('protectTracks',[])
    retry=0 if r['mode']=='Quick' else min(3,max(0,int(r['budget'])))
    guides={};issues=[];report=[];outputs=[];created=[];leads={};generated=0
    def track(i):
        y=engine.audio(r['files'][i]) if r['files'][i] else np.zeros_like(source)
        if y.shape!=source.shape:raise ValueError('Check the duration of the selected vocal stem.')
        return y
    def write(i,y,label,selected,seed):
        name=engine.save(y);created.append(name)
        outputs.append(dict(index=i,file=name,name=label,peaks=engine.peaks(y),selected=selected,seed=seed))
    def mark(i,role,z,a,b,problem):
        issues.append(f"{a/S:.2f}s • {role} · {z['name']} · {problem}")
    try:
        for i in sorted(set(it[0] for it in roles)):
            leads[i]=track(i)
        for k,(i,role,z,a,b) in enumerate(roles):
            name=r['cast'][str(i)]['name']
            title=f"{name} · {z['name']}"
            emit('Section',title,k,len(roles))
            y=leads[i]
            groups=lines(z,a,b,r['bpm'])
            key=z.get('tonality',r['key'])
            protected=i in protect or z['locked'] or z.get('performanceLocked') or any(l*S<=a and h*S>=b for l,h in locks)
            if protected:
                if not activity(y[a:b]):mark(i,role,z,a,b,'protected and silent')
                report.append(title+' · protected');continue
            local=local_map(groups,a)
            existing=activity(y[a:b])>.06
            force=r.get('fresh',False)
            reused=set()
            if existing and not force:
                possible=[g for _,other,l,h in sections if not other['instrumental'] and other['singer'] in (role,'Both')
                          and other.get('tonality',r['key'])==key for g in lines(other,l,h,r['bpm'])]
                for group,kind in gaps(y,groups):
                    left,right=group[0][1],group[-1][2]
                    clip=donor(y,group,possible)
                    if clip is None or overlaps(left,right,locks):continue
                    stop=min(b,right+round(.15*S))
                    if overlaps(left,stop,locks):continue
                    fixed=np.zeros_like(y[left:stop])
                    n=min(len(clip),len(fixed));fixed[:n]=clip[:n]
                    splice(y,left,stop,fixed)
                    reused.add(left-a)
                    report.append(f'{title} · reused matching words at {left/S:.2f}s')
            score,missing=assess(y[a:b],local,source[a:b],engine,key)
            missing=[g for g in missing if g[0][0][1] not in reused]
            if existing and not missing and not force:
                if not reused and not overlaps(a,b,locks) and not z.get('melodyLocked'):
                    onset=production.vocal_onset(y[a:b])
                    if onset and onset>1.5*S:moved,seconds=production.align_entry(y[a:b])
                    if onset and onset>1.5*S and not gaps(moved,local):
                        y[a:b]=moved;report.append(f'{title} · adjusted entry by {seconds:.2f}s')
                    if score>.3:
                        fixed=y[a:b].copy()
                        count=finish_audio(fixed,key,engine,float(fixed.std()))
                        if count:
                            y[a:b]=fixed;report.append(f'{title} · gently tuned {count} sustained notes')
                report.append(title+' · kept existing performance');continue
            attempts=1+retry
            best=y[a:b].copy();before=best.copy()
            choices=[]
            anchor=before if existing else None
            if r['cast'][str(i)].get('anchor'):
                anchor=engine.audio(r['cast'][str(i)]['anchor'])[a:b]
            for attempt in range(attempts):
                if b-a<5*S:
                    mark(i,role,z,a,b,'under five seconds and no matching phrase available');break
                emit('Candidate',title,attempt+1,attempts)
                job=r
                if attempt==3 and existing and not force and len(missing)==1:
                    j=local.index(missing[0][0])
                    text=[v for v in z['lyrics'].splitlines() if v.strip() and not v.strip().startswith('[')]
                    if 0<j<len(groups)-1 and len(text)==len(groups):
                        lo=groups[j-1][0][1]/S
                        hi=groups[j+2][0][1]/S if j+2<len(groups) else b/S
                        if hi-lo>=5:job=dict(r,repairWindow=(lo,hi,'\n'.join(text[j-1:j+2])))
                params=request(job,i,z,a,b,attempt)
                generated+=1
                try:
                    candidate=render(params)
                except ValueError as exc:
                    if 'No audible vocal' not in str(exc) and 'Nothing changed' not in str(exc):raise
                    report.append(title+' · silent candidate rejected');continue
                created.append(candidate['file'])
                raw=engine.audio(candidate['file'])
                seg=raw[a:b].copy()
                emit('Review',title,attempt+1,attempts)
                cost,holes=assess(seg,local,source[a:b],engine,key)
                distance=production.tone_distance(anchor,seg) if anchor is not None else None
                if distance is not None:cost+=distance*12
                report.append(f"{title} · seed {params['seed']} · {len(holes)} suspect phrases")
                if cost>=1000:continue
                choices.append((cost,seg,params['seed']))
                if r['mode']=='Studio':
                    outputs.append(dict(index=i,file=candidate['file'],name=title+' · candidate '+str(attempt+1),peaks=candidate['peaks'],selected=False,seed=params['seed']))
                if not holes and cost<6 and (r['mode']!='Studio' or len(choices)>=min(3,attempts)):break
            if choices:
                cost,choice,seed=min(choices,key=lambda item:item[0])
                if not existing or force:
                    if not (i==1 and (r.get('guide') or r.get('notes'))):
                        from phrasing import compose
                        plan=compose(dict(r,seed=seed,register=r['cast'][str(i)]['gender']),engine.scale(key),engine.names)
                        guides.setdefault(str(i),[]).extend(n for n in plan if a/S<=n['start']<b/S)
                if not existing or force:
                    best=choice.copy()
                if not existing and not overlaps(a,b,locks):
                    for left,right in repair_pairs(best,choices,local):
                        report.append(f'{title} · joined alternate lines at {(a+left)/S:.2f}s')
                # Preserve the surrounding performance. Fill only weak lines, including
                # adjacent lines when the end of one take deteriorates.
                for group,kind in gaps(best,local):
                    left=group[0][1];right=group[-1][2]
                    if left in reused or overlaps(a+left,a+right,locks):continue
                    pool=[c for c in choices if not gaps(c[1],[group])]
                    if not pool:continue
                    _,replacement,_=min(pool,key=lambda item:item[0])
                    clip=replacement[left:right].copy()
                    if activity(clip)<.28:continue
                    if existing:
                        clip,joined=combine_prefix(clip,[c[1][left:right] for c in choices],group)
                        if joined:report.append(title+' · joined alternate entry')
                    ref=best.std()
                    if ref>.008:clip*=np.clip(ref/max(.001,float(clip.std())),.78,1.30)
                    splice(best,left,right,clip)
                    report.append(f'{title} · replaced phrase at {(a+left)/S:.2f}s')
                if not existing or force:
                    onset=production.vocal_onset(best)
                    if onset and onset>S*1.5 and groups:
                        moved,seconds=production.align_entry(best)
                        if len(gaps(moved,local))<len(gaps(best,local)):
                            best=moved;report.append(f'{title} · advanced entrance {seconds:.2f}s')
                if not np.array_equal(best,before):
                    fixed=best.copy()
                    count=finish_audio(fixed,key,engine,.082,not z.get('melodyLocked'))
                    if existing and not force:
                        same=np.all(best==before,axis=1)
                        fixed[same]=before[same]
                    for l,h in locks:
                        l=max(a,round(l*S));h=min(b,round(h*S))
                        if l<h:fixed[l-a:h-a]=before[l-a:h-a]
                    y[a:b]=fixed
                    if count:report.append(f'{title} · gentle tuning on {count} sustained notes')
            pending=[g for g in gaps(y,groups) if g[0][0][1]-a not in reused]
            if pending or activity(y[a:b])<.06:
                mark(i,role,z,a,b,f'{len(pending)} phrases still uncertain' if pending else 'no audible lead')
            if not choices and existing and force:mark(i,role,z,a,b,'no replacement available, previous take retained')
        emit('Balance','Preparing synchronized stems')
        for i,y in leads.items():
            if not np.array_equal(y,track(i)):
                write(i,y,'Automatic · '+r['cast'][str(i)]['name'],True,r['seed'])
        if r.get('backing') and 2 not in protect:
            emit('Harmony','Arranging backing from the assigned singers')
            prev=track(2);back=prev.copy()
            for _,z,a,b in sections:
                if z['locked'] or z.get('performanceLocked'):continue
                mode=z['harmony']
                if mode=='Auto':mode=r['harmony'] if 'chorus' in z['name'].lower() else 'Off'
                if z['instrumental'] or mode=='Off':back[a:b]=0;continue
                base=leads[3 if z['singer']=='B' else 1][a:b]
                if activity(base)<.05 or b-a<S//4:continue
                local=dict(r,key=z.get('tonality',r['key']))
                harmony=engine.transform(base,local,a/S,mode)
                if mode in ('Choir','Two parts'):
                    harmony=harmony_mix(harmony,engine.transform(base,local,a/S,'Lower third'))
                    if mode=='Choir':harmony+=engine.transform(base,local,a/S,'Double')*.25
                splice(back,a,b,harmony*.72)
            for l,h in locks:
                j,k=round(l*S),round(h*S);back[j:k]=prev[j:k]
            if not np.array_equal(back,prev) and np.any(back):write(2,back,'Automatic · harmony',True,r['seed'])
        emit('Inspect','Checking takes and measuring pitch')
        files=list(r['files'])
        for stem in outputs:
            if stem['selected']:files[stem['index']]=stem['file']
        actions=production.smart(dict(files=files),engine.audio)['actions'] if r.get('autoMix') else []
        return dict(stems=outputs,warnings=issues,productionLog=report,renders=generated,actions=actions,guides=guides)
    finally:
        retain={o['file'] for o in outputs} if sys.exc_info()[0] is None else set()
        for f in set(created)-retain:Path(f).unlink(missing_ok=True)

def harmony_mix(high,low):
    return high*[.8,.24]+low*[.24,.8]

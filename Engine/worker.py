import os,sys,json,shutil,subprocess,tempfile,signal,uuid,re,math
from pathlib import Path
base=Path(__file__).resolve().parent
sys.path.insert(0,str(base))
import production
from phrasing import compose,preserve,guide_lyrics,quiet_words
import numpy as np,soundfile as sf,imageio_ffmpeg as ff
from scipy import signal as sig,ndimage as ndi
from scipy.io import wavfile
S=44100
names='C C# D Eb E F F# G Ab A Bb B'.split()
def msg(s):print(s,flush=True)
def new():return str(uuid.uuid4())+'.wav'
def audio(file):
    if Path(file).name!=file or Path(file).is_symlink():raise ValueError('Unsafe asset name')
    x,s=sf.read(file,dtype='float32',always_2d=True)
    if s!=S or x.shape[1]!=2:raise ValueError('Expected stereo 44.1 kHz PCM')
    return x
def save(y):
    f=new()
    if not np.isfinite(y).all():raise ValueError('Invalid audio samples')
    sf.write(f,y,S,subtype='FLOAT')
    return f
def peaks(y):
    w=max(1,math.ceil(len(y)/2400))
    return [float(np.max(np.abs(y[i:i+w]))) for i in range(0,len(y),w)]
def convert(src):
    f=new()
    subprocess.run([ff.get_ffmpeg_exe(),'-nostdin','-v','error','-i',src,'-vn','-ar','44100','-ac','2','-c:a','pcm_f32le',f],check=True)
    with sf.SoundFile(f) as stream:
        if stream.frames<=0:raise ValueError('Empty recording')
        info=stream.frames
    if info>44100*300:
        # Keep long PCM files on disk while computing analysis.
        from scipy.io import wavfile
        rate,mapped=wavfile.read(f,mmap=True)
        if rate!=S or mapped.shape!=(info,2):raise ValueError('Unsupported PCM format')
        return mapped,f
    return audio(f),f
def analyse(y):
    msg('Detecting pulse and harmony')
    dur=len(y)/S
    production.resources(dur)
    if dur<2 or max(peaks(y))<1e-5:raise ValueError('Choose a non-silent recording longer than two seconds')
    x=sig.resample_poly(y.mean(axis=1),1,4)
    win=2048;hop=110;sr=S/4
    frames=np.lib.stride_tricks.sliding_window_view(x,win)[::hop]
    freqs=np.fft.rfftfreq(win,1/sr)
    midi=np.rint(69+12*np.log2(np.maximum(freqs,1)/440)).astype(int)
    bank=np.eye(12)[midi%12]*((freqs>=48)&(freqs<1400))[:,None]
    onset=[];ch=[];bands=[];energy=[]
    for j in range(0,len(frames),1500):
        sp=np.abs(np.fft.rfft(frames[j:j+1500]*np.hanning(win)))
        onset.extend(np.maximum(np.diff(np.log1p(sp),axis=0,prepend=sp[:1]),0).mean(axis=1))
        ch.extend(np.einsum("ij,jk->ik",sp**1.25,bank))
        bands.extend(np.stack([np.log1p(sp[:,a:b].mean(axis=1)) for a,b in [(4,22),(22,70),(70,210),(210,500),(500,940)]],axis=1))
        energy.extend(np.sum(sp**2,axis=1))
    onset=np.array(onset);fs=sr/hop
    curve=onset-onset.mean()
    ac=sig.correlate(curve,curve)[len(curve)-1:];ac/=max(ac[0],1e-10)
    def score(bpm):
        t=60*fs/bpm
        return sum(w*np.interp(t*i,np.arange(len(ac)),ac,right=0) for i,w in [(1,1),(2,.72),(4,.55),(.5,.2)])*np.exp(-.6*np.log(bpm/108)**2)
    bpms=np.arange(60,186,.25)
    ac=ac[:int(fs*5)]
    scores=[score(z) for z in bpms]
    tempo=float(bpms[np.argmax(scores)])
    ch=np.array(ch);ch/=np.maximum(1e-6,ch.sum(axis=1,keepdims=True))
    profiles=[np.roll(p,i) for p in ([6.35,2.23,3.48,2.33,4.38,4.09,2.52,5.19,2.39,3.66,2.29,2.88],[6.33,2.68,3.52,5.38,2.6,3.53,2.54,4.75,3.98,2.69,3.34,3.17]) for i in range(12)]
    key=int(np.argmax([np.corrcoef(p,ch.mean(axis=0))[0,1] for p in profiles]))
    chords=[]
    for j in np.arange(0,dur,120/tempo):
        c=ch[round(j*fs):round((j+120/tempo)*fs)]
        if len(c)==0:continue
        c=c.mean(0)
        idx=max(range(24),key=lambda i:c[i%12]*1.4+c[(i+(3 if i>=12 else 4))%12]+c[(i+7)%12])
        note=names[idx%12]+('m' if idx>=12 else '')
        if not chords or chords[-1]['name']!=note:chords.append(dict(time=round(float(j),3),name=note))
    msg('Comparing recurring sections')
    feat=np.array(bands); feat=(feat-feat.mean(0))/(.05+feat.std(0))
    unit=240/tempo
    bars=np.arange(0,dur,unit)
    # Non-maximum suppression on measured bar contrasts. Prefer a nearby
    # phrase boundary only where there is also strong local evidence.
    change={}
    w=round(unit*1.7*fs)
    for j in range(2,len(bars)-1):
        k=round(bars[j]*fs)
        change[j]=np.linalg.norm(feat[k-w:k].mean(0)-feat[k:k+w].mean(0))
    threshold=max(.94,np.median(list(change.values()))*1.25) if change else 1
    selected=[]
    # A repeated phrase length can break a tie between nearby peaks.
    recurring={n:sum(min(2,v) for k,v in change.items() if k%n==0)/max(1,len(change)//n)**.7 for n in range(3,min(17,len(change)//3+1))}
    period=max(recurring,key=recurring.get) if recurring else 0
    for j in sorted(change,key=change.get,reverse=True):
        if change[j]<threshold:break
        aligned=round(j/4)*4
        if abs(aligned-j)==1 and change.get(aligned,0)>.69*change[j]:j=aligned
        if period:
            near=round(j/period)*period
            if abs(near-j)<=period*.4 and change.get(near,0)>.62*change[j] and change.get(near,0)>.8*threshold:j=near
        if all(abs(j-k)>=4 for k in selected) and j>=3 and dur/unit-j>=2:
            selected.append(j)
    cuts=[0.]+[float(bars[j]) for j in sorted(selected)]
    vectors=[feat[round(l*fs):round(h*fs)].mean(0) for l,h in zip(cuts,cuts[1:]+[dur])]
    loud=int(np.argmax([z.mean() for z in vectors]))
    sections=[]
    for i,t in enumerate(cuts):
        inst=False;label='Verse'
        if len(cuts)>2 and i==0 and vectors[i].mean()<-.25:label='Intro';inst=True
        elif i==len(cuts)-1 and dur-t<.77*(cuts[1] if len(cuts)>1 else dur):label='Outro'
        elif len(cuts)>1 and np.linalg.norm(vectors[i]-vectors[loud])<.85:label='Chorus'
        elif i>2 and min(np.linalg.norm(vectors[i]-v) for v in vectors[1:i])>.8:label='Bridge'
        end=cuts[i+1] if i+1<len(cuts) else dur
        region=slice(round(t*fs),round(end*fs))
        suggestions=production.section_evidence(onset[region],ch[region],fs,tempo,profiles,names)
        if label=='Bridge' and i+1<len(cuts) and sections[-1]['name']=='Chorus' and np.linalg.norm(vectors[i+1]-vectors[loud])<.85:
            suggestions['suggestedSolo']=True
        sections.append(dict(**suggestions,name=label,start=round(t,3),instrumental=inst,lyrics='',locked=False,singer='A',harmony='Auto'))
    production.repetitions(sections,dur,ch,feat,fs)
    return dict(**production.evidence(y,dur,tempo),bpm=tempo,key=names[key%12]+(' minor' if key>=12 else ' major'),duration=dur,chords=chords,sections=sections,confidence=float(max(0,min(ac[round(60*fs/tempo)],1))),peak=max(peaks(y)),rms=float(np.sqrt(sum(np.sum(chunk**2,dtype=np.float64) for chunk in np.array_split(y,max(1,int(dur/10))))/len(y)/2)))
def result(file,y,**kwargs):return dict(file=file,peaks=peaks(y),**kwargs)
def entry(r):
    op=r['op']
    if op in ('autoProduce','visualPitch'):
        import automatic
        engine=sys.modules[__name__]
        if op=='visualPitch':return automatic.chart(engine,audio(r['file']),r)
        return automatic.run(r,engine)
    if op=='archive':return production.archive(r)
    if op=='preflight':return production.preflight(r)
    if op=='match':return production.levels(r['files'],r['begin'],r['end'])
    if op=='balance':return production.smart(r,audio)
    if op=='assistant':
        from assistant import ask
        return ask(r)
    if op=='import':
        y,f=convert(r['source'])
        if r['index']==0:return result(f,y,analysis=analyse(y))
        n=round(S*r['duration'])
        y=np.pad(y[:n],((0,max(0,n-len(y))),(0,0)))
        sf.write(f,y,S,subtype="FLOAT")
        return result(f,y)
    if op in ('export','measure','aaf','dry'):
        if op=='dry':
            import delivery
            return delivery.dry(r)
        import delivery
        return delivery.aaf(r) if op=='aaf' else delivery.encode(r)
    if op=='generate':
        if r.get('punch'):
            if not any(a<=round(r['begin']*S)<round(r['end']*S)<=b for _,_,a,b in spans(r)):
                raise ValueError('Keep the phrase inside one section.')
            r=dict(r,sections=[dict(z) for z in r['sections']])
        active=[z for _,z,a,b in spans(r) if a<round(r['end']*S) and b>round(r['begin']*S)
                and not z['instrumental'] and not z['locked'] and not z.get('performanceLocked')
                and z['singer'] in (r['role'],'Both') and z['lyrics'].strip()]
        if not active:raise ValueError('Select editable lyrics for the chosen singer.')
        maps={(z.get('tempo',r['bpm']),z.get('tonality',r['key']),z.get('beats',r.get('meter',4))) for z in active}
        if r.get('bySection') or len(maps)>1:return render_sections(r)
        bpm,key,meter=maps.pop()
        r=dict(r,bpm=bpm,key=key,meter=meter)
    return produce(r)
def render_sections(r):
    selected=[(z,max(a,round(r['begin']*S)),min(b,round(r['end']*S))) for _,z,a,b in spans(r)
              if b>round(r['begin']*S) and a<round(r['end']*S) and not z['locked'] and not z.get('performanceLocked') and not z['instrumental']
              and z['singer'] in (r['role'],'Both') and z['lyrics'].strip()]
    if not selected:raise ValueError('No unlocked sections with lyrics assigned to this singer.')
    if any(b-a<5*S for _,a,b in selected):raise ValueError('Section mode needs at least five seconds per vocal section. Merge short sections or use one performance.')
    files=list(r['files'])
    interim=None
    warnings=[];cost=0.
    try:
        for i,(z,a,b) in enumerate(selected):
            msg(f"Section {i+1}/{len(selected)} · {z['name']}")
            result=produce(dict(r,files=files,begin=a/S,end=b/S,bySection=False,
                                bpm=z.get('tempo',r['bpm']),meter=z.get('beats',r.get('meter',4)),key=z.get('tonality',r['key'])))
            cost+=result.get('penalty',0.)
            warnings.extend(result.get('warnings',[]))
            if interim:Path(interim).unlink(missing_ok=True)
            interim=files[r['index']]=result['file']
        result['warnings']=warnings;result['penalty']=cost
        interim=None
        return result
    finally:
        if interim:Path(interim).unlink(missing_ok=True)
def spans(r):
    sections=r['sections']
    for i,z in enumerate(sections):
        a=round(z['start']*S);b=round((sections[i+1]['start'] if i+1<len(sections) else r['duration'])*S)
        if b<=a or a<0:raise ValueError('Check section boundaries')
        yield i,z,a,b
def pitches(y):
    import parselmouth as pm
    p=pm.Sound(y.mean(axis=1),sampling_frequency=S).to_pitch_ac(time_step=.01,pitch_floor=75,pitch_ceiling=850,silence_threshold=.07)
    f=p.selected_array['frequency'];m=69+12*np.log2(f.clip(1)/440)
    return p.xs(),np.where(f>0,m,0)
def pitchNotes(y):
    t,m=pitches(y);smooth=ndi.median_filter(m,9)
    notes=[]
    for a in range(0,len(m),5):
        h=round(float(smooth[a]),2)
        if h<=0:continue
        if notes and abs(notes[-1]['pitch']-h)<.65 and t[a]-notes[-1]['end']<.06:notes[-1]['end']=float(t[a]+.05)
        else:notes.append(dict(start=float(t[a]),end=float(t[a]+.05),pitch=h))
    return [z for z in notes if z['end']-z['start']>.09]
def scale(key):
    k,mode=key.split()
    return sorted([j for j in range(12,115) if (j-names.index(k))%12 in ([0,2,4,5,7,9,11] if mode=='major' else [0,2,3,5,7,8,10])])
def transform(y,r,at,mode):
    from parselmouth import Sound
    from parselmouth.praat import call
    snd=Sound(y.mean(1),sampling_frequency=S)
    manip=call(snd,'To Manipulation',.01,75,850)
    tier=call(manip,'Extract pitch tier')
    call(tier,'Remove points between',0,snd.duration)
    t,m=pitches(y);p=ndi.median_filter(m,11)
    sc=scale(r['key']);changes=r['chords']
    for a,h,c in zip(t,m,p):
        if h<=0:continue
        if c<=0:c=h
        idx=int(np.argmin(np.abs(np.array(sc)-c)));target=sc[idx]
        shift=0
        if mode=='Tune':
            amount=r['tune']
            shift=(target-c)*amount+(h-c)*(r.get('vibratoScale',1)-1)
            if r.get('noteTarget') is not None:
                edge=min(1.,min(a,snd.duration-a)/max(.003,r.get('transition',.045)))
                shift=((r['noteTarget']-c)*amount+(h-c)*(r.get('vibratoScale',1)-1))*max(0,edge)
        elif mode=='Edit':shift=r['shift']
        elif mode=='Double':shift=.07*np.sin(8*a)+.06
        elif mode=='Octave':shift=-12
        else:
            target=sc[max(0,min(len(sc)-1,idx+{'Lower third':-2,'Fifth':4}.get(mode,2)))]
            chord=next((z['name'] for z in reversed(changes) if z['time']<=at+a),'')
            if chord.rstrip('m') in names:
                root=names.index(chord.rstrip('m'))
                choices=[x for x in sc if (x-root)%12 in (0,3 if chord.endswith('m') else 4,7) and 2<=abs(x-c)<=9 and (x-c)*(target-c)>0]
                if choices:target=min(choices,key=lambda x:abs(x-target))
            shift=target-c
        call(tier,'Add point',a,440*2**((h+shift-69)/12))
    call([tier,manip],'Replace pitch tier')
    v=call(manip,'Get resynthesis (overlap-add)').values[0]
    return np.repeat(np.pad(v,(0,max(0,len(y)-len(v))))[:len(y),None],2,axis=1)
def melody(r,y):
    import mido
    mid=mido.MidiFile();tr=mid.add_track('Lead')
    notes=r.get('notes') or compose(r,scale(r['key']),names)
    if r.get('composeOnly') or r.get('op')!='melody':return dict(notes=notes)
    # Integrate tempo changes in seconds so note boundaries survive a DAW round trip.
    events=[]
    for z in r['sections'] or [dict(start=0)]:
        bpm=z.get('tempo',r['bpm'])
        key=z.get('tonality',r['key']).replace(' major','').replace(' minor','m')
        key={'G#':'Ab','D#':'Eb','Abm':'G#m','Dbm':'C#m'}.get(key,key)
        at=z['start']
        events.append((at,0,mido.MetaMessage('set_tempo',tempo=mido.bpm2tempo(bpm))))
        events.append((at,0,mido.MetaMessage('time_signature',numerator=z.get('beats',r.get('meter',4)),denominator=4)))
        events.append((at,0,mido.MetaMessage('key_signature',key=key)))
    for z in notes:
        n=int(round(z['pitch']))
        events.extend([(z['start'],2,mido.Message('note_on',note=n,velocity=91)),
                       (z['end'],1,mido.Message('note_off',note=n))])
    tick=last=elapsed=0
    tempo=mido.bpm2tempo(r['bpm'])
    for at,order,event in sorted(events,key=lambda e:e[:2]):
        tick+=mido.second2tick(at-elapsed,mid.ticks_per_beat,tempo)
        elapsed=at
        event.time=round(tick)-last
        last=round(tick)
        tr.append(event)
        if event.type=='set_tempo':tempo=event.tempo
    with tempfile.TemporaryDirectory(dir='.') as folder:
        out=Path(folder)/'Melody.mid'
        mid.save(str(out))
        os.replace(out,'Harmony.mid' if r.get('harmonyMidi') else 'Melody.mid')
    return dict(notes=notes)
def line_review(samples,part,a,b,l,h):
    # These windows are estimates. Silence indicates a review point, not a transcription.
    issues=[]
    lines=[line.strip() for line in part['lyrics'].splitlines() if line.strip() and not line.strip().startswith('[')]
    for j,line in enumerate(lines):
        aa=a+round((b-a)*j/len(lines));bb=a+round((b-a)*(j+1)/len(lines))
        if aa<l or bb>h or bb-aa<=.6*S:continue
        segment=samples[aa-l:bb-l]
        blocks=segment[:len(segment)//2205*2205].reshape(-1,2205,2)
        active=np.flatnonzero(np.std(blocks,axis=(1,2))>.018)
        if len(active)<len(blocks)*.31:
            issues.append(f'{aa/S:.1f}s • sparse vocal, check “{line[:50]}”')
        elif len(line.split())>=4 and (len(blocks)-active[-1]-1)*.05>max(1.25,(bb-aa)/S*.35):
            issues.append(f'{aa/S:.1f}s • early ending, verify “{" ".join(line.split()[-2:])}”')
    return issues

def produce(r):
    op=r['op'];files=r['files']
    if Path(files[0]).name!=files[0] or Path(files[0]).is_symlink():raise ValueError('Unsafe asset name')
    production.resources(sf.info(files[0]).duration)
    x=audio(files[0])
    idx=r['index'];n=len(x)
    prev=audio(files[idx]) if files[idx] else np.zeros_like(x)
    if op=='melody':return melody(r,x)
    if op=='midi':
        import mido
        t=0;active={};notes=[]
        for ev in mido.MidiFile(r['source']):
            t+=ev.time
            if ev.type=='note_on' and ev.velocity:active[ev.note]=t
            elif ev.type in ['note_off','note_on'] and ev.note in active:
                start=active.pop(ev.note)
                if start<min(t,r['duration']):notes.append(dict(start=start,end=min(t,r['duration']),pitch=ev.note))
        if not notes:raise ValueError('No playable MIDI notes inside the song')
        return dict(notes=preserve(r,notes))
    if op=='pitch':
        times,m=pitches(prev)
        return dict(notes=preserve(r,pitchNotes(prev)),curve=[dict(time=float(t),pitch=float(p)) for t,p in zip(times[::2],m[::2])])
    if op=='harmonyMidi':
        if not files[2]:raise ValueError('Arrange backing first')
        notes=pitchNotes(audio(files[2]))
        if not notes:raise ValueError('No pitched backing detected')
        return melody(dict(r,op='melody',notes=notes,harmonyMidi=True),x)
    if op=='audition':
        y=np.zeros_like(prev)
        for z in r['notes']:
            j=max(0,round(z['start']*S));k=min(len(y),round(z['end']*S))
            if k<=j:continue
            t=np.arange(k-j)/S;phase=2*np.pi*440*2**((z['pitch']-69)/12)*t
            y[j:k]+=(.14*(np.sin(phase)+.35*np.sin(2*phase))*np.minimum(1,np.minimum(t,t[-1]-t)*38))[:,None]
        if y.std()<.0001:raise ValueError('Compose or import guide notes first')
        return result(save(y),y)
    if op=='review':
        warnings=[];sc=scale(r['key']);notes=pitchNotes(prev)
        for i,z,a,b in spans(r):
            area=prev[a:b]
            if len(area)<1:continue
            audible=(idx not in (1,3) or z.get('singer','A') in ('Both','A' if idx==1 else 'B'))
            if not z['instrumental'] and audible:
                onset=production.vocal_onset(area)
                if z['lyrics'] and onset is not None and onset>S*1.5:
                    warnings.append(f'{a/S:.3f}s • voice enters {onset/S:.2f}s into section. Check for late entry.')
                warnings.extend(line_review(area,z,a,b,a,b))
                warnings.extend(quiet_words(area,z,a/S,b/S,r['bpm'],a/S))
            if abs(area).max()>=1:warnings.append(f"{a/S:.2f}s • possible clipping")
            if z['instrumental'] and area.std()>.01:warnings.append(f"{a/S:.2f}s • vocal in instrumental region")
            if audible and not z['instrumental'] and z['lyrics'] and area.std()<.012:warnings.append(f"{a/S:.2f}s • check for missing words")
            if len(z['lyrics'].split())>3.4*(b-a)/S:warnings.append(f"{a/S:.2f}s • dense lyric phrasing")
        for z in notes:
            if z['end']-z['start']<.3:continue
            part=next((p for p in reversed(r['sections']) if p['start']<=z['start']),{})
            d=min(abs(n-z['pitch']) for n in scale(part.get('tonality',r['key'])))
            if d>.39:warnings.append("%.2fs • sustained pitch %.0f cents from scale, check by ear"%(z['start'],100*d))
        return dict(warnings=warnings,answer=f"Checked {len(notes)} note groups. Pronunciation requires listening.")
    lo=max(0,round(S*r['begin']));hi=min(n,round(S*r['end']))
    if hi-lo<.08*S:raise ValueError('Select a longer interval')
    target=prev.copy();parts=list(spans(r));warnings=[]
    if op=='alignEntry':
        if not any(a==lo and b==hi and not z['instrumental'] and not z['locked'] and not z.get('performanceLocked') for _,z,a,b in parts):
            raise ValueError('Select one unlocked vocal section.')
        if any(u*S<hi and v*S>lo for u,v in r.get('protectedRanges',[])):raise ValueError('A protected range overlaps this section.')
    if op=='stack':
        stack=np.zeros_like(prev)
        for layer in r['layers']:
            gain=10**(max(-60,min(6,layer['db']))/20)
            pan=min(1,max(-1,layer['pan']))
            stack+=audio(layer['file'])*np.array([min(1,1-pan),min(1,1+pan)])*gain
        if not np.any(stack):raise ValueError('Choose audible backing layers')
        source=stack/max(1,np.max(abs(stack))/.95)
    if op=='generate':
        patch=(lo,hi)
        if r.get('punch'):
            region=next(((z,a,b) for _,z,a,b in parts if a<=lo<hi<=b),None)
            if not region or not files[idx]:raise ValueError('Select a phrase inside one existing vocal section.')
            z,a,b=region
            if any(u*S<hi and v*S>lo for u,v in r.get('protectedRanges',[])):raise ValueError('Phrase overlaps a protected range.')
            lo,hi=a,b
            if r.get('pronunciation','').strip():
                if z.get('lyricsLocked'):raise ValueError('Unlock lyrics to change pronunciation.')
                z['lyrics']=r['pronunciation'].strip()
            guideFile=files[idx]
            if r.get('anchor'):
                anchored=audio(r['anchor'])[lo:hi]
                if len(anchored) and anchored.std()>.006:guideFile=r['anchor']
            r=dict(r,guide=guideFile,mixedGuide=False,pickup=False)
        if not r.get('notes') and not r.get('guide'):r['notes']=melody(r,x)['notes']
        if hi-lo<5*S:raise ValueError('Select at least five seconds for ACE-Step')
        lines=[];cue=x[lo:hi]*.59
        for i,z,a,b in parts:
            if b<=lo or a>=hi:continue
            silent=z['instrumental'] or z['singer'] not in [r['role'],'Both']
            label=z['name'].strip().replace('[','').replace(']','')
            if label.lower()=='final chorus':label='Chorus'
            lines.append(('[Instrumental Intro]' if i==0 else '[Instrumental]') if silent else '['+label+']\n'+guide_lyrics(z,r['bpm'],a/S,b/S))
        if not any('\n' in q and q.split('\n',1)[1].strip() for q in lines):raise ValueError('Write lyrics for this singer first')
        leadin=0
        if r.get('guide'):
            # Include the preceding pickup in the reference, then retain only the requested frames.
            leadin=min(lo,round(S*60/r['bpm'])) if r.get('pickup',False) else 0
            guide=audio(r['guide'])[lo-leadin:hi]
            cue=guide if r.get('mixedGuide') else x[lo-leadin:hi]*.53+guide*1.52
        elif r.get('wordGuide',True):
            from guide import make
            cue=cue*.87+make(r,parts,lo,hi)[:,None]*.235
        elif r.get('notes'):
            for z in r['notes']:
                j=max(lo,round(z['start']*S));k=min(hi,round(z['end']*S))
                if k<=j:continue
                t=np.arange(k-j)/S;phase=2*np.pi*440*2**((z['pitch']-69)/12)*t
                cue[j-lo:k-lo]+=(.14*(np.sin(phase)+.35*np.sin(2*phase))*np.minimum(1,np.minimum(t,t[-1]-t)*38))[:,None]
        with tempfile.TemporaryDirectory() as td:
            td=Path(td)
            wavfile.write(td/'cue.wav',48000,sig.resample_poly(cue,160,147,axis=0).astype('float32'))
            job={k:r[k] for k in ['seed','bpm','key','meter','language','tags','steps','strength','comfy','separator']}
            job['lyrics']='\n\n'.join(lines)
            (td/'job.json').write_text(json.dumps(job))
            proc=subprocess.Popen([str(Path(r['comfy'])/'.venv/bin/python'),'-I','-u',str(base/'neural.py'),'job.json'],cwd=td)
            previous=signal.getsignal(signal.SIGTERM)
            def stop_child(*_):
                proc.terminate()
                raise SystemExit(143)
            signal.signal(signal.SIGTERM,stop_child)
            try:
                if proc.wait():raise ValueError('Local synthesis stopped. Check model paths, Metal and log.')
            finally:
                signal.signal(signal.SIGTERM,previous)
            y,sr=sf.read(td/'isolated.wav',always_2d=True)
        y=y[leadin:]
        y=np.pad(y[:hi-lo],((0,max(0,hi-lo-len(y))),(0,0)))
        if r.get('punch'):
            y=y[patch[0]-lo:patch[1]-lo]
            lo,hi=patch
        if np.max(abs(y))<.005:raise ValueError('No audible vocal. Select the full verse for context, change the seed or attach a vocal guide.')
    elif op=='harmony':
        if not files[1]:raise ValueError('Load a lead vocal')
        source=audio(files[1])
    elif op=='comp':source=audio(r['take'])
    for i,z,a,b in parts:
        l=max(a,lo);h=min(b,hi)
        if h<=l or z['locked'] or z.get('performanceLocked'):continue
        if op=='generate':
            if z['instrumental'] or z['singer'] not in [r['role'],'Both']:
                target[l:h]=0;continue
            frag=y[l-lo:h-lo]
            if frag.std()<.014:warnings.append(z['name']+' • weak or missing vocal')
            warnings.extend(line_review(frag,z,a,b,l,h))
            warnings.extend(quiet_words(frag,z,a/S,b/S,r['bpm'],l/S))
        elif op=='harmony':
            if z['instrumental']:
                target[l:h]=0;continue
            mode=z['harmony']
            if mode=='Auto':mode=r['harmony'] if 'chorus' in z['name'].lower() else 'Off'
            if mode=='Off':target[l:h]=0;continue
            msg('Arranging '+z['name'])
            local=dict(r,key=z.get('tonality',r['key']))
            frag=transform(source[l:h],local,l/S,mode)
            if mode in ('Choir','Two parts'):
                low=transform(source[l:h],local,l/S,'Lower third')
                frag=frag*[.8,.24]+low*[.24,.8]
                if mode=='Choir':frag+=transform(source[l:h],local,l/S,'Double')*.32
        elif op=='stack':
            if z['instrumental'] or z['harmony']=='Off':target[l:h]=0;continue
            frag=source[l:h]
        elif op=='comp':frag=source[l:h]
        elif op=='paste':
            offset=round(r['copyFrom']*S)+l-lo
            if offset<0 or offset+h-l>n:raise ValueError('Phrase is outside the song')
            frag=prev[offset:offset+h-l]*10**(min(6,max(-60,r.get('gain',0)))/20)
        elif op=='region':
            frag=prev[l:h].copy()
            treatment=r['treatment']
            if treatment=='Fade in':frag*=np.linspace(0,1,len(frag))[:,None]
            if treatment=='Fade out':frag*=np.linspace(1,0,len(frag))[:,None]
            if treatment=='Silence':frag[:]=0
            if treatment=='Gain':frag*=10**(r['gain']/20)
            if treatment=='Stereo width':
                center=frag.mean(axis=1,keepdims=True)
                frag=center+(frag-center)*r['width']
            if treatment=='De-ess':
                high=sig.sosfilt(sig.butter(2,5500,fs=S,btype='high',output='sos'),frag,axis=0)
                det=np.sqrt(np.clip(ndi.uniform_filter1d(np.mean(high**2,axis=1),600),0,None))
                frag-=high*np.clip((det-.009)*22,0,r['amount'])[:,None]
            if treatment=='Gate':
                det=np.sqrt(np.clip(ndi.uniform_filter1d(np.mean(frag**2,axis=1),1800),0,None))
                frag*=np.clip(det/max(1e-6,.04*r['amount']),0,1)[:,None]
            if treatment=='Saturation':frag=np.tanh(frag*(1+4*r['amount']))/(1+3*r['amount'])
            if treatment=='Double':
                d=min(len(frag),round(.024*S))
                frag[d:]+=frag[:-d].copy()[:,::-1]*r['amount']*.45
        elif op=='alignEntry':
            frag,seconds=production.align_entry(prev[l:h])
            warnings.append(f'{l/S:.3f}s • advanced the entrance by {seconds:.2f}s. Check the last word.')
        elif op=='move':
            j=np.arange(l,h)-round(S*r['shift']/1000)
            frag=prev[j.clip(l,h-1)]*((j>=l)&(j<h))[:,None]
        else:frag=transform(prev[l:h],dict(r,key=z.get('tonality',r['key'])),l/S,op)
        fade=np.clip(np.minimum(np.arange(h-l),np.arange(h-l)[::-1])/(S*max(.001,r.get('fade',.015))),0,1)[:,None]
        target[l:h]+=fade*(frag-target[l:h])
    for interval in r.get('protectedRanges',[]):
        a,b=[max(0,min(n,round(t*S))) for t in interval]
        target[a:b]=prev[a:b]
    if np.array_equal(prev,target):raise ValueError('Nothing changed. Check locks, assignment and selection.')
    notes=pitchNotes(target)
    penalty=0.
    if op=='generate':
        flags,penalty=production.check(target,x,notes,r)
        warnings+=flags
        if files[idx] or r.get('anchor'):
            anchor=audio(r['anchor']) if r.get('anchor') else prev
            distance=production.tone_distance(anchor[lo:hi],target[lo:hi])
            if distance is None and r.get('anchor'):
                distance=production.tone_distance(anchor,target[lo:hi])
            if distance is not None:
                penalty+=distance*3
                if distance>.26:warnings.append('Tone differs from the reference take. Compare the singer and recording by ear.')
    return result(save(target),target,notes=notes,warnings=warnings,penalty=penalty+10*len(warnings))
if __name__=='__main__':
    req=json.loads(Path(sys.argv[1]).read_text())
    if req.get('op')=='assistant':req['progress']=str(Path(sys.argv[2]).with_name('stream.json'))
    out=entry(req)
    Path(sys.argv[2]).write_text(json.dumps(out,allow_nan=False))

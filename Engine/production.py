"""Signal-based review, local arrangement aids and non-destructive vocal processing."""
from pathlib import Path
import math, os, tempfile, subprocess, re, json
import numpy as np
from scipy import signal
import soundfile as sf
from delivery import loudness
S=44100

def levels(files,lo,hi):
    result=[]
    with tempfile.TemporaryDirectory() as d:
        for i,name in enumerate(files):
            if Path(name).name!=name or Path(name).is_symlink():raise ValueError('Unsafe media path')
            with sf.SoundFile(name) as src:
                src.seek(min(len(src),round(lo*src.samplerate)))
                samples=src.read(round((hi-lo)*src.samplerate),dtype='float32')
                if len(samples)<src.samplerate*.4:raise ValueError('Compare at least 0.4 seconds')
                path=Path(d)/'meter.wav'
                sf.write(path,samples,src.samplerate,subtype='FLOAT')
                l,p,*_=loudness(path)
                if not math.isfinite(l):raise ValueError('The selected interval contains a silent take')
                result.append((l,p))
    target=min(min(l for l,_ in result),min(l-p-1 for l,p in result))
    return dict(gains=[target-l for l,_ in result],answer=f'Comparison target {target:.1f} LUFS. Monitoring trim only.')

def check(y,source,notes,r):
    flags=[];missing=0;distance=[];bleed=[];coverage=[]
    start=r['begin'];end=r['end']
    for i,z in enumerate(r['sections']):
        a=max(start,z['start']);b=min(end,r['sections'][i+1]['start'] if i+1<len(r['sections']) else r['duration'])
        if b-a<.25 or z['instrumental'] or z['locked'] or z.get('performanceLocked') or z['singer'] not in (r['role'],'Both'):continue
        lo,hi=round(a*S),round(b*S)
        seg=y[lo:hi].mean(1)
        if not len(seg):continue
        if abs(y[lo:hi]).max()>=1:flags.append(f'{a:.2f}s • peak at or above full scale')
        if len(seg)>S:
            inst=source[lo:hi].mean(1)[::8]
            voice=seg[::8]
            similarity=abs(float(np.dot(inst,voice)))/max(1e-8,float(np.linalg.norm(inst)*np.linalg.norm(voice)))
            bleed.append(similarity)
            if similarity>.52:flags.append(f'{a:.2f}s • strong similarity to accompaniment, check leakage')
        voiced=sum(max(0,min(b,n['end'])-max(a,n['start'])) for n in notes)
        if z['lyrics'].strip():
            coverage.append(min(1.,voiced/max(.01,(b-a)*.48)))
            if voiced<.1*(b-a):flags.append(f'{a:.2f}s • very little pitched singing found')
        for n in notes:
            if a<=n['start']<b and n['end']-n['start']>.28:
                distance.append(abs(n['pitch']-round(n['pitch'])))
        if np.max(abs(np.diff(seg)))>.85:flags.append(f'{a:.2f}s • abrupt amplitude change, inspect for a click')
    # Used solely to sort candidates. Never expose a subjective quality grade.
    penalty=len(flags)*10+(1-np.mean(coverage) if coverage else 1)+np.mean(distance or [0])+np.mean(bleed or [0])
    return flags,float(penalty)

def evidence(x,dur,tempo):
    # Local onset autocorrelation constrained to the pulse neighborhood. Low-confidence
    # windows do not change the ruler or the project's authoritative BPM.
    hop=441
    data=x[:len(x)//hop*hop].reshape(-1,hop,2)
    envelope=np.concatenate([np.sqrt(np.mean(block**2,axis=(1,2))) for block in np.array_split(data,max(1,len(data)//1000))])
    onsets=np.maximum(0,np.diff(np.log(envelope+.0001)))
    pulse=[]
    for j in range(0,len(onsets)-600,800):
        area=onsets[j:j+1200];area=area-area.mean()
        ac=signal.correlate(area,area,method='fft')[len(area)-1:]
        if ac[0]<1e-7:continue
        lo=max(1,int(6000/tempo*.74));hi=int(6000/tempo*1.35)
        pos=lo+int(np.argmax(ac[lo:hi]))
        if ac[pos]/ac[0]>.18:pulse.append(dict(time=j/100,bpm=round(6000/pos,1),confidence=round(float(ac[pos]/ac[0]),2)))
    rms_db=20*np.log10(np.maximum(1e-6,envelope))
    part=rms_db[rms_db>-65]
    return dict(pulse=pulse,dynamics=float(np.percentile(part,95)-np.percentile(part,10)) if len(part) else 0)

def smart(r,read):
    gains=[];metrics=[];body=[]
    for i,name in enumerate(r['files']):
        if not name:continue
        y=read(name)
        mono=y.mean(1)
        sel=mono[:len(mono)//4410*4410].reshape(-1,4410)
        power=(sel**2).mean(axis=1)
        active=power[power>max(1e-9,power.max()*.003)]
        if len(active)==0:continue
        rms=10*np.log10(active.mean())
        peak=20*np.log10(max(.000001,abs(y).max()))
        level=min(6,-3-peak,[-18,-17,-24,-17][i]-rms)
        gains.append(dict(track=i,parameter='volume',value=float(max(-60,level))))
        filt=signal.sosfilt(signal.butter(2,[900,3300],fs=S,btype='band',output='sos'),mono)
        body.append((i,np.std(filt)/max(.000001,np.std(mono))))
        metrics.append(f'{i+1} • active RMS {rms:.1f} dBFS, peak {peak:.1f} dBFS')
        if i:
            gains.extend([dict(track=i,parameter='reverb',value=16 if i==2 else 8),dict(track=i,parameter='threshold',value=float(np.clip(rms+4,-32,-8)))])
    if not gains:raise ValueError('No audible signal to balance')
    if len(body)>1 and body[0][0]==0 and body[0][1]>.28:
        gains.append(dict(track=0,parameter='mid',value=-1.8))
    return dict(actions=gains,answer='Proposed starting balance. Measure the sum before export.\n'+'\n'.join(metrics))

def archive(r):
    import zipfile
    output=Path(r['output']).resolve()
    root=Path.cwd().resolve()
    if output.is_relative_to(root) or output.suffix.lower()!='.zip':raise ValueError('Choose a ZIP outside the current project')
    with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
        path=Path(tmp)/'session.zip'
        with zipfile.ZipFile(path,'w',compression=zipfile.ZIP_DEFLATED,compresslevel=2) as z:
            for file in sorted(root.rglob('*')):
                if file.is_symlink():raise ValueError('Restore linked media inside the project first')
                if file.is_file() and not file.name.startswith('.'):
                    z.write(file,str(Path(root.name)/file.relative_to(root)))
        with zipfile.ZipFile(path) as z:
            if z.testzip() is not None:raise ValueError('Archive verification failed')
        os.replace(path,output)
    return {}

def preflight(r):
    import importlib.util, shutil,sys
    base=Path(r['comfy'])
    expected='ace_step_1.5_turbo_aio.safetensors'
    paths=[base/'.venv/bin/python',base/'comfy_extras/nodes_ace.py',base/'models/checkpoints'/expected,Path(r['separator'])]
    report=[]
    for f in paths:
        report.append((f'{f.stat().st_size/1e6:,.1f} MB' if f.is_file() else 'Missing')+' • '+str(f))
    for module in ['numpy','scipy','soundfile','imageio_ffmpeg','mido','parselmouth','aaf2','pyworld']:
        report.append(module+' • '+('available' if importlib.util.find_spec(module) else 'missing'))
    if paths[0].is_file():
        test=subprocess.run([str(paths[0]),'-I','-c',"import importlib.util as u;print(', '.join(m+' '+('available' if u.find_spec(m) else 'missing') for m in ['torch','numpy','scipy']))"],capture_output=True,timeout=12,text=True)
        report.append('Comfy environment • '+(test.stdout.strip() or 'failed to start'))
    report.append(f'{shutil.disk_usage(".").free/1e9:,.1f} GB free on project volume')
    report.append('Both weight hashes are checked at generation time.')
    return dict(answer='\n'.join(report))

def section_evidence(onsets,chroma,fs,tempo,profiles,names):
    """Conservative suggestions only. A repeated accent need not be a downbeat."""
    out={}
    if len(chroma)<fs*4 or not np.any(chroma):return out
    mean=chroma.mean(axis=0)
    if np.std(mean)>.001:
        scores=np.array([np.corrcoef(p,mean)[0,1] for p in profiles])
        key=int(scores.argmax())
        if scores[key]>.52 and np.ptp(np.sort(scores)[-2:])>.04:
            out['suggestedKey']=names[key%12]+(' minor' if key>=12 else ' major')
    x=onsets-onsets.mean()
    ac=signal.correlate(x,x,method='fft')[len(x)-1:]
    if ac[0]<1e-8:return out
    ac/=ac[0]
    lags=np.arange(round(fs*60/185),min(len(ac)//3,round(fs*60/60)+1))
    if not len(lags):return out
    score=ac[lags]+.5*ac[2*lags]-.18*abs(np.log(60*fs/lags/tempo))
    lag=int(lags[score.argmax()])
    # Strong bar accents can make every second beat win. Check subdivision
    # energy against the song pulse before accepting a half-time change.
    half=round(lag/2)
    if abs(60*fs/half-tempo)<tempo*.15 and ac[half]>.38*ac[lag]:
        lag=half
    if ac[lag]<.18:return out
    out['suggestedTempo']=round(60*fs/lag,1)
    if len(x)>=lag*9:
        accents=[]
        for m in (3,4):
            k=m*lag;d=max(2,round(k*.02))
            accents.append(ac[k-d:k+d+1].max())
        if abs(accents[0]-accents[1])>.10 and max(accents)>.22:
            out['suggestedMeter']=[3,4][int(np.argmax(accents))]
    return out

def tone_distance(a,b):
    """Compare spectral envelopes as a review cue, never identify a person."""
    def envelope(x):
        if len(x)<S//2:return None
        frames=np.lib.stride_tricks.sliding_window_view(x.mean(1),2048)[::1024]
        frames=frames[::max(1,len(frames)//600)]
        power=np.mean(frames**2,axis=1)
        loud=frames[power>max(.00001,.08*np.max(power))]
        if len(loud)<10:return None
        power=np.abs(np.fft.rfft(loud*np.hanning(2048)))**2
        bands=np.array([power[:,l:h].sum(1) for l,h in zip([4,12,24,48,96,192],[12,24,48,96,192,380])])
        return np.sqrt(np.mean(bands/np.maximum(bands.sum(0),1e-12),axis=1))
    x,y=envelope(a),envelope(b)
    if x is None or y is None:return None
    return float(np.clip(1-x@y,0,1))

def repetitions(sections,duration,chroma,features,fs):
    """Align the chord and timbre contours of similarly sized passages."""
    patterns=[]
    for i,part in enumerate(sections):
        a=part['start']
        b=sections[i+1]['start'] if i+1<len(sections) else duration
        if b-a<4 or part['instrumental'] or part.get('suggestedSolo'):continue
        cuts=np.linspace(round(a*fs),min(len(chroma),round(b*fs)),17,dtype=int)
        harmony=np.array([chroma[l:h].mean(0) for l,h in zip(cuts,cuts[1:])])
        harmony/=np.maximum(1e-8,np.linalg.norm(harmony,axis=1,keepdims=True))
        color=features[cuts[0]:cuts[-1]].mean(0)
        best=.84
        for j,length,other,tone in patterns:
            if abs(length/(b-a)-1)>.15:continue
            score=float(np.mean(np.sum(other*harmony,axis=1))-.06*np.linalg.norm(color-tone))
            if score>best:
                part['repeatOf']=j
                best=score
        patterns.append((i,b-a,harmony,color))
    # A single loud passage is insufficient evidence of a refrain.
    if sum(z['name']=='Chorus' for z in sections)==1:
        for z in sections:
            if z['name']=='Chorus' and 'repeatOf' not in z:z['name']='Section'

def resources(seconds,available=None,free=None):
    """Check temporary PCM and working buffers before allocating a render."""
    import shutil
    if available is None:
        if hasattr(os,'sysconf') and 'SC_PHYS_PAGES' in os.sysconf_names:
            available=os.sysconf('SC_PHYS_PAGES')*os.sysconf('SC_PAGE_SIZE')
        elif os.uname().sysname=='Darwin':
            available=int(subprocess.check_output(['/usr/sbin/sysctl','-n','hw.memsize']))
    need=math.ceil(seconds*S*8)
    if available and available>0 and need*7>available*.75:
        raise ValueError('Insufficient memory for this length. Split the source into shorter files before processing.')
    if free is None:free=shutil.disk_usage('.').free
    if free<need*3+32*1024**2:raise ValueError('Insufficient project space for audio and temporary renders.')

def vocal_onset(samples):
    """First sustained onset in 20 ms frames, ignoring low-level separator bleed."""
    hop=S//50
    frames=samples[:len(samples)//hop*hop].reshape(-1,hop,2)
    if len(frames)<5:return None
    level=np.sqrt(np.mean(frames**2,axis=(1,2)))
    threshold=max(.005,float(np.percentile(level,95))*.12)
    voice=np.flatnonzero(np.convolve((level>threshold).astype(int),np.ones(5),'valid')>=4)
    if not len(voice):return None
    return int(voice[0])*hop

def align_entry(samples,lead=.16):
    onset=vocal_onset(samples)
    if onset is None:raise ValueError('No sustained voice in the section.')
    shift=onset-round(S*lead)
    if shift<round(.18*S):raise ValueError('No late entry detected. The source remains active.')
    result=np.zeros_like(samples)
    result[:-shift]=samples[shift:]
    fade=min(round(S*.015),len(samples)-shift)
    result[len(samples)-shift-fade:len(samples)-shift]*=np.linspace(1,0,fade)[:,None]
    return result,shift/S

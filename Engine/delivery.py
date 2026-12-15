"""Non-destructive analysis and delivery from an already rendered graph."""
from pathlib import Path
import numpy as np,subprocess,tempfile,os,json,re,imageio_ffmpeg as ff,soundfile as sf
def loudness(path):
    cmd=[ff.get_ffmpeg_exe(),'-nostdin','-hide_banner','-i',str(path),'-af','loudnorm=I=-14:TP=-1.5:LRA=11:print_format=json','-f','null','-']
    text=subprocess.run(cmd,capture_output=True,text=True,check=True).stderr
    data=json.loads(text[text.rindex('{'):text.rindex('}')+1])
    return [float(data[k]) for k in ('input_i','input_tp','input_lra','input_thresh','target_offset')]
def inspect(path):
    i,p,l,_,_=loudness(path)
    samples=np.zeros((2,2))
    cmd=[ff.get_ffmpeg_exe(),'-nostdin','-hide_banner','-i',str(path),'-af','ebur128=framelog=info','-ac','2','-f','f32le','pipe:1']
    with tempfile.TemporaryFile() as logs:
        with subprocess.Popen(cmd,stdout=subprocess.PIPE,stderr=logs) as proc:
            while True:
                block=proc.stdout.read(524288)
                if not block:break
                data=np.frombuffer(block,dtype='<f4').reshape(-1,2)
                samples+=np.einsum('ij,ik->jk',data,data)
            if proc.wait():raise ValueError('Unable to decode for loudness review')
        logs.seek(0)
        short=[float(n) for n in re.findall(r' S:\s*(-?\d+\.\d+)',logs.read().decode(errors='ignore'))]
        maximum=f'{max(short):.1f} LUFS maximum short-term' if short and max(short)>-100 else 'short-term unavailable'
    cor=samples[0,1]/max(1e-12,(samples[0,0]*samples[1,1])**.5)
    return dict(answer=f'{i:.1f} LUFS integrated   •   {maximum}   •   {p:.1f} dBTP   •   {l:.1f} LU range   •   stereo correlation {cor:.2f}',warnings=(['True peak above −1 dBTP. Reduce master level.'] if p>-1 else [])+(['Check mono compatibility.'] if cor<0 else []))
def encode(r):
    src=Path(r['source']);out=Path(r['output'])
    if r['op']=='measure':return inspect(src)
    ext=out.suffix.lower()
    if ext not in ['.mp3','.m4a','.aiff','.wav','.flac','.alac']:raise ValueError('Choose the correct file extension')
    depth=r['depth'];codec='pcm_'+('f' if depth==32 else 's')+str(depth)+('be' if ext=='.aiff' else 'le')
    if r.get('alac'):args=['-c:a','alac']
    elif ext in ['.mp3','.m4a']:args=['-b:a',str(r['bitrate'])+'k']
    elif ext in ['.aiff','.wav']:args=['-c:a',codec]
    else:args=['-c:a','flac','-sample_fmt','s32' if depth>16 else 's16']
    filters=[]
    target=r.get('target',0)
    if target:
        i,tp,l,th,o=loudness(src)
        if not np.isfinite([i,tp,l,th,o]).all():raise ValueError('Cannot normalize silence')
        # Preserve dynamics. Reserve extra peak headroom before lossy encoding.
        gain=min(target-i,(-2.2 if ext in ['.mp3','.m4a'] else -1.5)-tp)
        filters.append(f'volume={gain}dB')
    if depth==16 and ext in ['.wav','.aiff','.flac']:filters.append('aresample=osf=s16:dither_method=triangular')
    cmd=[ff.get_ffmpeg_exe(),'-nostdin','-v','error','-y','-i',str(src)]
    if filters:cmd+=['-af',','.join(filters)]
    cmd+=['-ar',str(r['rate'])]+args
    for k,v in r['metadata'].items():cmd+=['-metadata',k+'='+v]
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        tmp=Path(td)/('render'+ext)
        subprocess.run(cmd+[str(tmp)],check=True)
        if tmp.stat().st_size<100:raise ValueError('Empty output')
        check=subprocess.run([ff.get_ffmpeg_exe(),'-nostdin','-hide_banner','-i',str(tmp),'-f','null','-'],capture_output=True,check=True,text=True)
        if str(r['rate'])+' Hz' not in check.stderr or 'stereo' not in check.stderr:raise ValueError('Format validation failed')
        if ext in ['.wav','.flac','.mp3','.aiff'] and abs(sf.info(tmp).duration-sf.info(src).duration)>.08:raise ValueError('Duration mismatch')
        response=inspect(tmp) if target else {}
        os.replace(tmp,out)
    return response
def arranged(r,i,src):
    if Path(src).name!=src or Path(src).is_symlink():raise ValueError('Invalid stem')
    x,s=sf.read(src,dtype='float32')
    for start,end in r.get('silence',[[],[],[],[]])[i]:
        x[max(0,start):end]=0
    return x,s

def dry(r):
    dest=Path(r['output'])
    if dest.suffix.lower()!='.wav':raise ValueError('Use a WAV destination')
    x,s=arranged(r,r['index'],r['source'])
    with tempfile.TemporaryDirectory(dir=dest.parent) as temp:
        path=Path(temp)/'dry.wav'
        sf.write(path,x,s,subtype='FLOAT')
        os.replace(path,dest)
    return {}

def aaf(r):
    import aaf2
    out=Path(r['output'])
    with tempfile.TemporaryDirectory(dir=out.parent) as td:
        temp=Path(td)/'Session.aaf'
        with aaf2.open(str(temp),'w') as f:
            comp=f.create.CompositionMob('VocalFoundry')
            f.content.mobs.append(comp);comp.usage='Usage_TopLevel'
            for i,src in enumerate(r['files']):
                if not src:continue
                if Path(src).name!=src:raise ValueError('Invalid asset')
                name=['Instrumental','Lead A','Harmony','Lead B'][i]
                wav=str(Path(td)/(name+'.wav'));x,s=arranged(r,i,src);sf.write(wav,x,s,subtype='PCM_24')
                m=f.create.MasterMob(name);f.content.mobs.append(m)
                slot=m.import_audio_essence(wav,edit_rate=s)
                seq=comp.create_sound_slot(s);seq.name=name
                seq['PhysicalTrackNumber'].value=i+1
                seq.segment.components.append(m.create_source_clip(slot.slot_id,media_kind='sound',length=len(x)))
                seq.segment.length=len(x)
        with aaf2.open(str(temp)) as f:
            if len(list(f.content.essencedata))!=sum(bool(z) for z in r['files']):raise ValueError('Missing AAF source')
        os.replace(temp,out)
    return {}

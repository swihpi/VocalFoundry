"""Private temporary vocal cues. Never used as an output stem."""
import re,subprocess,tempfile
from pathlib import Path
import numpy as np,soundfile as sf
from scipy.signal import resample_poly
import pyworld as pw
voices={'en':'Samantha','ro':'Ioana','de':'Anna','fr':'Thomas','it':'Alice','nl':'Xander','es':'Monica','pt':'Luciana','ja':'Kyoko','ko':'Yuna','zh':'Tingting'}
def stretch(data,sr,dur,pitch,previous,attack=1.,release=1.):
    s=22050
    x=np.pad(resample_poly(data,s,sr),(1102,1102)).astype(float)
    frames=max(15,round(dur*200)+8)
    active=np.where(abs(x)>.01*abs(x).max())[0]
    if not len(active):return np.zeros(frames*220)
    f,t=pw.dio(x,s,f0_floor=70,f0_ceil=480)
    f=pw.stonemask(x,f,t,s)
    sp=pw.cheaptrick(x,f,t,s)
    ap=pw.d4c(x,f,t,s)
    lo=max(0,active[0]/s*200-2);hi=min(len(f)-2,active[-1]/s*200+2)
    voiced=np.where((f>0)&(t*200>=lo)&(t*200<=hi))[0]
    a,c=np.percentile(voiced,[23,67]) if len(voiced)>3 else [lo+(hi-lo)*.2,lo+(hi-lo)*.7]
    factor=min(.96,.72*frames/max(1,a-lo+hi-c))
    attackFrames=(a-lo)*factor*min(2,max(.35,attack))
    releaseFrames=(hi-c)*factor*min(2,max(.35,release))
    fit=min(1.,.85*frames/max(1.,attackFrames+releaseFrames))
    pos=np.interp(np.arange(frames),[0,attackFrames*fit,frames-releaseFrames*fit,frames],[lo,a,c,hi])
    u=np.arange(frames)/200
    ns=pitch+np.clip(previous-pitch,-2.2,2.2)*np.exp(-u/.043)-.32*np.exp(-u/.08)+.21*np.sin(2*np.pi*5.25*u)*np.clip((u-.17)*3,0,1)+.05*np.sin(8*u)
    j=pos.astype(int);q=(pos-j)[:,None]
    def interp(arr):return arr[j]*(1-q)+arr[j+1]*q
    hz=440*2**((ns-69)/12)
    hz[f[np.round(pos).astype(int)]==0]=0
    z=pw.synthesize(hz,interp(sp),np.minimum(1,interp(ap)*1.03+.009),s)
    z*=np.minimum(1,np.minimum(np.arange(len(z)),np.arange(len(z))[::-1])/410)
    z*=1-.22*np.linspace(0,1,len(z))**3
    return resample_poly(z,2,1)/max(1e-4,np.std(z))
def make(r,parts,lo,hi):
    S=44100;out=np.zeros(hi-lo);jobs=[];notes=r['notes']
    for i,part,a,b in parts:
        if part['instrumental'] or part['singer'] not in [r['role'],'Both'] or b<=lo or a>=hi:continue
        from phrasing import word_plan,articulation
        for original,word,t,h,edit in word_plan(part,a/S,b/S,r['bpm']):
            if h*S<=lo or t*S>=hi:continue
            for segment,left,right in articulation(word,t,h,edit):
                local=[n for n in notes if left<=n['start']<right]
                target=min(local or notes,key=lambda z:abs(z['start']-left))['pitch'] if notes else 65
                jobs.append((segment.lower().replace("’","'"),round(left*S)-lo,right-left,target,edit))
    cache={};prev=62
    with tempfile.TemporaryDirectory() as td:
        for i,(word,start,dur,note,edit) in enumerate(jobs):
            if word not in cache:
                f=Path(td)/(str(i)+'.aiff')
                spoken={'i':'eye','a':'uh','the':'thuh','to':'too'}.get(word,word) if r['language']=='en' else word
                subprocess.run(['/usr/bin/say','-v',voices[r['language']],'-r','145','-o',str(f),'--',spoken],timeout=10,check=True)
                samples,sr=sf.read(f)
                if len(samples)<100:raise ValueError('System voice unavailable. Attach a guide recording.')
                cache[word]=(samples,sr)
            z=stretch(*cache[word],min(4,max(.1,dur)),note,prev,edit.get('attack',1),edit.get('release',1));prev=note
            if word in "a i the and to with my you that we was were at in".split():z*=.74
            l=max(0,start);h=min(len(out),start+len(z))
            if h>l:out[l:h]+=z[l-start:h-start]
            if i%10==0:print(f'Preparing private cue · {i+1}/{len(jobs)} words',flush=True)
    return (1.8*np.tanh(out/1.8)).astype('float32')

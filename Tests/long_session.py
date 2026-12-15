"""Explicit synthetic ten-minute import stress test."""
import sys,os,tempfile,resource
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'Engine'))
import worker,numpy as np,soundfile as sf
with tempfile.TemporaryDirectory() as folder:
    os.chdir(folder)
    t=np.arange(44100*2)/44100
    y=.12*np.sin(2*np.pi*220*t)*np.exp(-7*(t%.5))
    with sf.SoundFile('long.wav','w',samplerate=44100,channels=1) as f:
        for i in range(300):f.write(y)
    result=worker.entry(dict(op='import',source='long.wav',index=0))
    assert result['analysis']['duration']==600 and len(result['peaks'])<=2400
    print('PASS 600 s',result['analysis']['bpm'],'peak RSS MiB',round(resource.getrusage(resource.RUSAGE_SELF).ru_maxrss/1024**2))

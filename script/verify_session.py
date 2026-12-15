"""Verify artifacts of the optional live acceptance run without another model call."""
from pathlib import Path
import sys,os,json,filecmp
import soundfile as sf
import numpy as np
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'Engine'))
from worker import entry,S,audio
from delivery import inspect
source=Path(sys.argv[1]).resolve()
out=Path(sys.argv[2]).resolve()
project=out/'Crossing.vocalfoundry'
os.chdir(project)
song=json.loads(Path('Project.json').read_text())
assert filecmp.cmp(source,'Original.mp3',shallow=False)
tracks=song['tracks']
reading=song['reading']
takes=tracks[1]['takes']
assert len(takes)>=3 and len(tracks[2]['takes'])>=1
a,b=audio(takes[1]['file']),audio(takes[2]['file'])
start,end=[round(z['start']*S) for z in reading['sections'][1:3]]
assert np.array_equal(a[:start],b[:start]) and np.array_equal(a[end:],b[end:])
assert not np.array_equal(a[start:end],b[start:end])
for name in ['Lead.wav','Mix.mp3','Mix.wav']:
    info=sf.info(out/name)
    assert abs(info.duration-reading['duration'])<.05
    print(name,info.frames,inspect(out/name)['answer'])
print('PASS source and all samples outside verse identical')

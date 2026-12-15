import os,sys,pathlib,tempfile,unittest
root=pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0,str(root/'Engine'))
from worker import *
class Studio(unittest.TestCase):
 def setUp(self):
    self.dir=tempfile.TemporaryDirectory()
    self.old=os.getcwd();os.chdir(self.dir.name)
    s=44100;t=np.arange(s*10)/s
    x=np.repeat((.15*np.sin(440*2*np.pi*t))[:,None],2,axis=1).astype('float32')
    self.file=save(x);self.raw=x
    self.r=dict(index=1,files=[self.file,self.file,'',''],duration=10,bpm=120,begin=0,end=10,seed=1,key='C major',chords=[dict(name='C',time=0)],sections=[dict(name='Verse',start=0,lyrics='Sing today',locked=False,instrumental=False),dict(name='Chorus',start=5,lyrics='Keep this',locked=True,instrumental=False)])
 def tearDown(self):
    os.chdir(self.old);self.dir.cleanup()
 def test_lock(self):
    for op in ('Edit','move'):
        o=entry(dict(self.r,op=op,shift=3))
        y=audio(o['file'])
        self.assertTrue(np.array_equal(y[5*S:],self.raw[5*S:]))
        self.assertFalse(np.array_equal(y[:5*S],self.raw[:5*S]))
 def test_selection(self):
    z=entry(dict(self.r,op='Edit',shift=-2,begin=1,end=3))
    y=audio(z['file'])
    self.assertTrue(np.array_equal(y[:S],self.raw[:S]))
    self.assertTrue(np.array_equal(y[3*S:],self.raw[3*S:]))
 def test_midi(self):
    z=entry(dict(self.r,op='melody'))
    q=entry(dict(self.r,op='midi',source='Melody.mid'))
    self.assertEqual(len(q['notes']),len(z['notes']))
 def test_preserve_midi(self):
    pathlib.Path('Melody.mid').write_bytes(b'original')
    self.assertTrue(melody(dict(self.r,op='generate'),self.raw)['notes'])
    self.assertEqual(pathlib.Path('Melody.mid').read_bytes(),b'original')
 def test_section_queue(self):
    from unittest.mock import patch
    for part in self.r['sections']:part['singer']='A'
    req=dict(self.r,op='generate',role='A',bySection=True)
    with patch('worker.produce',side_effect=lambda r:produce(dict(r,op='Edit',shift=2))) as run:
        result=entry(req)
        self.assertEqual(run.call_count,1)
        self.assertTrue(np.array_equal(audio(result['file'])[5*S:],self.raw[5*S:]))
        self.r['sections'][1]['locked']=False
        result=entry(req)
        self.assertEqual(run.call_count,3)
        self.assertTrue(pathlib.Path(self.file).exists())
        self.assertFalse(np.array_equal(audio(result['file'])[5*S:],self.raw[5*S:]))
        self.assertFalse(np.array_equal(audio(result['file'])[:5*S],self.raw[:5*S]))
 def test_empty(self):
    with self.assertRaises(ValueError):analyse(np.zeros((S*4,2)))
 def test_file(self):
    with self.assertRaises(ValueError):audio('../foo.wav')
 def test_review(self):
    self.assertIsInstance(entry(dict(self.r,op='review'))['warnings'],list)
 def test_timing(self):
    for bpm in (75,100,130):
        y=np.zeros((20*S,2),dtype='float32')
        for t in np.arange(0,19.9,60/bpm):y[int(S*t):int(S*t)+500]=self.raw[:500]
        a=analyse(y)
        print('Click test',bpm,a['bpm'])
        self.assertLess(abs(a['bpm']-bpm),2)
 def test_mono(self):
    sf.write('in.wav',self.raw[:12345,0],48000)
    o=entry(dict(self.r,op='import',source='in.wav'))
    self.assertEqual(audio(o['file']).shape,(10*S,2))
if __name__=='__main__':unittest.main()

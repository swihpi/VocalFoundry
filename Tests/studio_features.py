import os,sys,pathlib,tempfile,unittest
root=pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0,str(root/'Engine'))
from worker import *
class Production(unittest.TestCase):
 def setUp(self):
    self.dir=tempfile.TemporaryDirectory()
    self.old=os.getcwd();os.chdir(self.dir.name)
    t=np.arange(6*S)/S
    self.x=np.repeat((.1*np.sin(440*2*np.pi*t))[:,None],2,axis=1).astype('float32')
    self.file=save(self.x)
    a=dict(name='Chorus',start=0,lyrics='Sing today',locked=False,instrumental=False,singer='A',harmony='Auto')
    self.r=dict(index=2,files=[self.file,self.file,self.file,''],duration=6,bpm=92,begin=0,end=6,seed=1,key='F major',chords=[],sections=[a])
 def tearDown(self):
    os.chdir(self.old);self.dir.cleanup()
 def test_matching(self):
    f=save(self.x*.5)
    g=entry(dict(self.r,files=[self.file,f],op='match'))['gains']
    self.assertAlmostEqual(g[0]-g[1],-6,delta=.2)
 def test_blend(self):
    source=save(self.x*.5)
    layers=[dict(file=self.file,db=0,pan=-1),dict(file=source,db=0,pan=1)]
    y=audio(entry(dict(self.r,op='stack',layers=layers,protectedRanges=[[1,2]]))['file'])
    self.assertTrue(np.array_equal(y[S:2*S],self.x[S:2*S]))
    self.assertTrue(np.allclose(y[3*S:4*S,1],self.x[3*S:4*S,1]*.5))
 def test_detect(self):
    curve=entry(dict(self.r,op='pitch'))['curve']
    self.assertAlmostEqual(curve[80]['pitch'],69,delta=.05)
 def test_correct(self):
    y=audio(entry(dict(self.r,op='Tune',noteTarget=70,tune=1,transition=.05,vibratoScale=.2))['file'])
    self.assertAlmostEqual(np.median(pitches(y)[1]),70,delta=.1)
 def test_midi(self):
    entry(dict(self.r,op='harmonyMidi'))
    self.assertTrue(Path('Harmony.mid').is_file())
 def test_balance(self):
    report=entry(dict(self.r,op='balance'))
    self.assertEqual(len([v for v in report['actions'] if v['parameter']=='volume']),3)
 def test_leakage(self):
    flags,_=production.check(self.x,self.x,pitchNotes(self.x),dict(self.r,role='A'))
    self.assertIn('leakage',str(flags))
 def test_missing(self):
    with self.assertRaises((ValueError,RuntimeError,OSError)):entry(dict(self.r,op='match',files=['absent.wav']))
if __name__=='__main__':unittest.main()

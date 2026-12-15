import os,sys,pathlib,tempfile,unittest
root=pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0,str(root/'Engine'))
from worker import *
class Regressions(unittest.TestCase):
 def setUp(self):
    self.dir=tempfile.TemporaryDirectory()
    self.old=os.getcwd();os.chdir(self.dir.name)
    t=np.arange(10*S)/S
    self.x=np.repeat((.1*np.sin(440*2*np.pi*t))[:,None],2,axis=1).astype('float32')
    self.file=save(self.x)
    a=dict(name='Verse',start=0,lyrics='Sing today',locked=False,instrumental=False,singer='A',harmony='Off')
    self.r=dict(index=2,files=[self.file,self.file,self.file,''],duration=10,bpm=92,begin=0,end=10,seed=1,key='F major',chords=[],sections=[a,dict(a,start=5,name='Chorus',locked=True)])
 def tearDown(self):
    os.chdir(self.old);self.dir.cleanup()
 def test_backing(self):
    self.r['sections'][0]['instrumental']=True
    y=audio(entry(dict(self.r,op='harmony'))['file'])
    self.assertFalse(y[:5*S].any())
    self.assertTrue(np.array_equal(y[5*S:],self.x[5*S:]))
    self.assertTrue(np.array_equal(audio(self.file),self.x))
 def test_melody(self):
    notes=[dict(start=4.8,end=5.1,pitch=66),dict(start=6,end=7,pitch=71)]
    for seed in range(3):
        q=entry(dict(self.r,op='melody',composeOnly=True,protectedNotes=notes,seed=seed))
        self.assertEqual([n for n in q['notes'] if n['end']>4.8],notes)
        self.assertFalse(Path('Melody.mid').exists())
    self.r['sections'][1].update(locked=False,melodyLocked=True)
    self.assertEqual(entry(dict(self.r,op='pitch',protectedNotes=notes))['notes'][-2:],notes)
 def test_early_ending(self):
    a=self.x[:5*S].copy()
    a[round(2.6*S):]=0
    z=dict(lyrics="We watched the last boat leave today")
    self.assertIn("leave today",line_review(a,z,0,5*S,0,5*S)[0])
    self.assertFalse(line_review(self.x[:5*S],z,0,5*S,0,5*S))
    self.assertFalse(line_review(a,z,0,5*S,0,3*S))
 def test_dry(self):
    entry(dict(op='dry',index=2,output='export.wav',source=self.file,silence=[[],[],[[0,S],[2*S,3*S]],[]]))
    a=audio('export.wav')
    self.assertEqual(a.shape,self.x.shape)
    self.assertFalse(a[:S].any());self.assertFalse(a[2*S:3*S].any())
    self.assertTrue(np.array_equal(a[S:2*S],self.x[S:2*S]))
 def test_protect_performance(self):
    self.r['sections'][1].update(locked=False,performanceLocked=True)
    y=audio(entry(dict(self.r,op='move',shift=150))['file'])
    self.assertTrue(np.array_equal(y[5*S:],self.x[5*S:]))
    self.assertFalse(np.array_equal(y[:5*S],self.x[:5*S]))
if __name__=='__main__':unittest.main()

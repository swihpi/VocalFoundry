"""Model-free coverage for the automatic production worker."""
from pathlib import Path
import tempfile, os, sys, unittest
import numpy as np
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'Engine'))
import automatic, worker
S=worker.S

class AutomaticProduction(unittest.TestCase):
    def setUp(self):
        self.home=Path.cwd()
        self.tmp=tempfile.TemporaryDirectory()
        os.chdir(self.tmp.name)
        t=np.arange(6*S)/S
        self.vocal=np.repeat((.1*np.sin(440*2*np.pi*t))[:,None],2,axis=1).astype('float32')
        self.original=worker.save(np.repeat((.04*np.sin(330*2*np.pi*t))[:,None],2,axis=1))
        section=dict(name='Chorus',start=0,lyrics='Sing my song',singer='Both',locked=False,instrumental=False,harmony='Auto')
        self.r=dict(files=[self.original,'','',''],sections=[section],mode='Automatic',budget=3,seed=10,
                    duration=6,cast={k:dict(name=k,tags='pop',gender='Female') for k in ('1','3')},
                    key='C major',chords=[],bpm=100,meter=4,harmony='Upper third',strength=.5)
        self.calls=[]
    def tearDown(self):
        os.chdir(self.home)
        self.tmp.cleanup()
    def synth(self,r):
        self.calls.append(r['role'])
        return worker.result(worker.save(self.vocal),self.vocal)
    def test_duet(self):
        answer=automatic.run(dict(self.r,backing=True,autoMix=True),worker,self.synth)
        self.assertEqual(self.calls,['A','B'])
        self.assertEqual([x['index'] for x in answer['stems']],[1,3,2])
        self.assertTrue(answer['actions'])
        self.assertEqual(set(answer['guides']),{'1','3'})
        self.assertEqual(len(list(Path().glob('*.wav'))),4)
    def test_lock(self):
        answer=automatic.run(dict(self.r,protectTracks=[3],protectedRanges=[[1,2]]),worker,self.synth)
        self.assertEqual(self.calls,['A'])
        self.assertTrue(answer['warnings'])
        self.assertFalse(worker.audio(answer['stems'][0]['file'])[S:2*S].any())
    def test_retries(self):
        def silent(r):
            self.calls.append(r['role'])
            raise ValueError('No audible vocal')
        for mode,count in [('Quick',2),('Automatic',8)]:
            self.calls.clear()
            result=automatic.run(dict(self.r,mode=mode,budget=30),worker,silent)
            self.assertEqual(len(self.calls),count)
            self.assertEqual(len(result['warnings']),2)
            self.assertFalse(result['stems'])
    def test_studio(self):
        result=automatic.run(dict(self.r,mode='Studio',budget=1),worker,self.synth)
        self.assertEqual(len(self.calls),4)
        self.assertEqual(sum(not s['selected'] for s in result['stems']),4)
    def test_current(self):
        self.r['files'][1]=self.r['files'][3]=worker.save(self.vocal)
        result=automatic.run(self.r,worker,self.synth)
        self.assertEqual(self.calls,[])
        self.assertEqual(result['stems'],[])
        chart=worker.entry(dict(self.r,op='visualPitch',file=self.r['files'][1],role='A'))
        self.assertTrue(chart['curve'] and chart['notes'])
        self.assertEqual(len(chart['words']),3)
    def test_failed_render_cleanup(self):
        def broken(r):
            if self.calls:raise RuntimeError('aborted')
            return self.synth(r)
        with self.assertRaises(RuntimeError):automatic.run(self.r,worker,broken)
        self.assertEqual([p.name for p in Path().glob('*.wav')],[self.original])
if __name__=='__main__':unittest.main()

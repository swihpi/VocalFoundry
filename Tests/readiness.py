"""Offline production checks with synthetic signals only."""
import os,sys,unittest,tempfile
from pathlib import Path
import numpy as np
from unittest.mock import patch
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'Engine'))
import production,phrasing,guide,worker
S=44100
class Readiness(unittest.TestCase):
    def setUp(self):
        self.z=dict(lyrics="Read the room",editedLyrics="Read the room",
            diction={"0":dict(word="Read",spoken="Reed",delayMs=60,length=.85,attack=.55,release=1.6)})
    def test_spelling(self):
        self.assertEqual(phrasing.guide_lyrics(self.z,90,0,4),"Reed the room")
        self.assertEqual(self.z['lyrics'],"Read the room")
        self.z['lyrics']="Read it again"
        self.assertEqual(phrasing.guide_lyrics(self.z,90,0,4),"Read it again")
    def test_articulation(self):
        parts=list(phrasing.articulation("fer-ree",1,2,dict(spoken="fer-ree",weights={"1":3})))
        self.assertAlmostEqual(parts[0][2],1.3)
        self.assertAlmostEqual(parts[1][2],2)
        self.assertEqual(len(list(phrasing.articulation("fer-ree",1,1.15,dict(spoken="fer-ree")))),1)
    def test_quiet(self):
        y=np.ones((4*S,2),dtype=np.float32)*.08
        words=list(phrasing.word_plan(self.z,0,4,90))
        self.assertAlmostEqual(words[0][2],.06)
        y[:round(words[0][3]*S)]=0
        self.assertIn('Read',phrasing.quiet_words(y,self.z,0,4,90,0)[0])
    def test_attack_release(self):
        t=np.arange(22050)/22050
        x=np.sin(2*np.pi*210*t)*np.minimum(1,t*3)*(1-t)
        a=guide.stretch(x,22050,.6,62,60)
        b=guide.stretch(x,22050,.6,62,60,.55,1.6)
        self.assertEqual(a.shape,b.shape)
        self.assertFalse(np.allclose(a,b))
        self.assertTrue(np.all(np.isfinite(b)))
    def test_memory_disk(self):
        with self.assertRaisesRegex(ValueError,'memory'):production.resources(3600,available=1_000_000_000,free=10**11)
        with self.assertRaisesRegex(ValueError,'space'):production.resources(3600,available=32*10**9,free=100)
        production.resources(3600,available=32*10**9,free=10**11)
    def test_alignment(self):
        with tempfile.TemporaryDirectory() as d:
            old=os.getcwd()
            try:
                os.chdir(d)
                t=np.arange(8*S)/S
                y=np.repeat((np.sin(t*440*np.pi)*.12)[:,None],2,axis=1).astype('float32')
                y[:2*S]=0
                f=worker.save(y)
                z=dict(locked=False,instrumental=False,lyrics='Sing today',name='Verse',start=0)
                req=dict(op='alignEntry',files=[f,f],index=1,begin=0,end=4,duration=8,sections=[z,dict(z,start=4,locked=True)])
                candidate=worker.audio(worker.entry(req)['file'])
                self.assertTrue(np.array_equal(candidate[4*S:],y[4*S:]))
                self.assertLess(production.vocal_onset(candidate),.25*S)
                with self.assertRaises(ValueError):worker.entry(dict(req,protectedRanges=[[1,1.3]]))
                with self.assertRaises(ValueError):production.align_entry(y*0)
            finally:os.chdir(old)
    def test_no_chorus(self):
        def parts():return [dict(start=0,name='Verse',instrumental=False),dict(start=12,name='Chorus',instrumental=False)]
        a=parts()
        harmony=np.zeros((2400,12));harmony[:1200,0]=1;harmony[1200:,4]=1
        color=np.zeros((2400,5))
        production.repetitions(a,24,harmony,color,100)
        self.assertNotIn('Chorus',[v['name'] for v in a])
        harmony[1200:]=harmony[:1200]
        a=parts();production.repetitions(a,24,harmony,color,100)
        self.assertEqual(a[1]['repeatOf'],0)
    def test_cancelled_batch(self):
        def part(t):return dict(start=t,name='Verse',instrumental=False,singer='A',locked=False,lyrics='Sing')
        with tempfile.TemporaryDirectory() as d:
            f=Path(d)/'interim.wav';f.touch()
            r=dict(sections=[part(0),part(6)],duration=12,begin=0,end=12,role='A',index=1,files=['source','original'],bpm=110,key='D major')
            with patch('worker.produce',side_effect=[dict(file=str(f)),InterruptedError()]):
                with self.assertRaises(InterruptedError):worker.render_sections(r)
            self.assertFalse(f.exists())
            self.assertEqual(r['files'][1],'original')
if __name__=='__main__':unittest.main()

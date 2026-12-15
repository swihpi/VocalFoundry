"""Model-free regression checks for local maps and short vocal repairs."""
import sys, os, tempfile, unittest, json
from pathlib import Path
from unittest.mock import patch
import mido
import numpy as np
import soundfile as sf
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'Engine'))
from worker import S, audio, save, entry, production

class Arrangement(unittest.TestCase):
    def setUp(self):
        self.dir=tempfile.TemporaryDirectory()
        self.old=os.getcwd()
        os.chdir(self.dir.name)
        t=np.arange(12*S)/S
        self.x=np.repeat((.1*np.sin(440*2*np.pi*t))[:,None],2,axis=1).astype('float32')
        self.file=save(self.x)
        part=dict(name='Verse',start=0,lyrics='Sing today',locked=False,instrumental=False,singer='A')
        self.r=dict(index=1,files=[self.file,self.file,'',''],duration=12,bpm=120,begin=0,end=12,seed=1,key='C major',
                    meter=4,chords=[],sections=[part,dict(part,start=6,tempo=90,tonality='D major',beats=3)],
                    role='A',tags='folk',language='en',steps=8,strength=.6,comfy='.',separator='weights',op='generate')
    def tearDown(self):
        os.chdir(self.old)
        self.dir.cleanup()
    def test_map(self):
        def fake(r):
            return dict(file=save(self.x),penalty=1)
        with patch('worker.produce',side_effect=fake) as render:
            result=entry(self.r)
            self.assertEqual([(c.args[0]['bpm'],c.args[0]['key'],c.args[0]['meter']) for c in render.call_args_list],
                             [(120,'C major',4),(90,'D major',3)])
            self.assertEqual(result['penalty'],2)
    def test_punch(self):
        def fake(cmd,cwd):
            self.assertIn('new words',json.loads((cwd/'job.json').read_text())['lyrics'])
            sf.write(cwd/'isolated.wav',self.x[:6*S]*.5,S,subtype='FLOAT')
            class Job:
                def wait(self):return 0
            return Job()
        with patch('worker.subprocess.Popen',side_effect=fake),patch('worker.signal.signal'):
            y=audio(entry(dict(self.r,begin=1,end=2,punch=True,pronunciation='new words'))['file'])
        self.assertTrue(np.array_equal(y[:S],self.x[:S]))
        self.assertTrue(np.array_equal(y[2*S:],self.x[2*S:]))
        self.assertFalse(np.array_equal(y[S:2*S],self.x[S:2*S]))
        self.assertEqual(self.r['sections'][0]['lyrics'],'Sing today')
    def test_protection(self):
        with patch('worker.subprocess.Popen') as model:
            for opts in [dict(begin=5,end=7),dict(begin=1,end=2,protectedRanges=[[1.5,2.1]])]:
                with self.assertRaises(ValueError):entry(dict(self.r,punch=True,**opts))
            self.r['sections'][0]['lyricsLocked']=True
            with self.assertRaises(ValueError):entry(dict(self.r,punch=True,begin=1,end=2,pronunciation='other'))
            model.assert_not_called()
    def test_midi(self):
        notes=[dict(start=5.5,end=7.5,pitch=64),dict(start=9,end=10,pitch=65)]
        entry(dict(self.r,op='melody',notes=notes))
        track=mido.MidiFile('Melody.mid').tracks[0]
        self.assertEqual([x.numerator for x in track if x.type=='time_signature'],[4,3])
        self.assertEqual([x.key for x in track if x.type=='key_signature'],['C','D'])
        restored=entry(dict(self.r,op='midi',source='Melody.mid'))['notes']
        for original,actual in zip(notes,restored,strict=True):
            for field in ('start','end'):self.assertAlmostEqual(original[field],actual[field],places=3)
    def test_tone(self):
        self.assertLess(production.tone_distance(self.x,self.x*.3),.001)
        self.assertIsNone(production.tone_distance(self.x,self.x*0))
        self.assertGreater(production.tone_distance(self.x,self.x[::5]),.26)
    def test_pulse(self):
        for meter in [3,4]:
            onset=np.zeros(1800);onset[::50]=.3;onset[::50*meter]=1
            evidence=production.section_evidence(onset,np.ones((1800,12)),100,120,[],[])
            self.assertEqual(evidence['suggestedTempo'],120)
            self.assertEqual(evidence['suggestedMeter'],meter)
if __name__=='__main__':unittest.main()

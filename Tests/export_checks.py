"""Small stereo fixtures exercise codec, archive, cancellation and missing model paths."""
import sys,pathlib,tempfile,os,zipfile,unittest,subprocess
from unittest.mock import patch
root=pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0,str(root/'Engine'))
from worker import *
class ExportChecks(unittest.TestCase):
 def setUp(self):
    self.tmp=tempfile.TemporaryDirectory()
    self.old=os.getcwd()
    self.base=Path(self.tmp.name)
    self.package=self.base/'test.vocalfoundry'
    self.package.mkdir()
    os.chdir(self.package)
    self.wav=save(np.repeat((.1*np.sin(np.arange(S*4)*2*np.pi*440/S))[:,None],2,axis=1))
    self.req=dict(source=self.wav,op='export',depth=24,rate=44100,metadata={'title':'Track'},target=-14,bitrate=320)
 def tearDown(self):
    os.chdir(self.old);self.tmp.cleanup()
 def test_archive(self):
    target=self.base/'bundle.zip'
    entry(dict(op='archive',output=str(target)))
    with zipfile.ZipFile(target) as f:self.assertEqual(f.read('test.vocalfoundry/'+self.wav),Path(self.wav).read_bytes())
    with self.assertRaises(ValueError):entry(dict(op='archive',output='recursive.zip'))
 def test_codecs(self):
    for typ,lossless in [('mp3',False),('m4a',True),('m4a',False),('wav',False),('aiff',False),('flac',False)]:
        with self.subTest(format=typ,alac=lossless):
            result=entry(dict(self.req,output=str(self.base/('out.'+typ)),alac=lossless))
            self.assertIn('maximum short-term',result['answer'])
 def test_interruption(self):
    file=self.base/'keep.mp3'
    file.write_bytes(b'prior')
    with patch('subprocess.run',side_effect=InterruptedError):
        with self.assertRaises(InterruptedError):entry(dict(self.req,output=str(file),target=0))
    self.assertEqual(file.read_bytes(),b'prior')
 def test_missing_runtime(self):
    report=entry(dict(op='preflight',comfy='no_such_folder',separator='missing'))
    self.assertIn('Missing',report['answer'])
 def test_no_external_file(self):
    Path('linked.wav').symlink_to(self.base/'elsewhere.wav')
    with self.assertRaises(ValueError):entry(dict(op='archive',output=str(self.base/'bundle.zip')))
if __name__=='__main__':unittest.main()

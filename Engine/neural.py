import os,sys,logging,json,hashlib
from pathlib import Path
base=Path(__file__).resolve().parent
r=json.loads(Path(sys.argv[1]).read_text())
root=Path(r['comfy']).resolve()
sys.path.insert(0,str(root))
sys.path.insert(0,str(base))
sys.argv=['VocalFoundry','--use-pytorch-cross-attention','--cpu-vae','--disable-all-custom-nodes']
os.environ['PYTORCH_ENABLE_MPS_FALLBACK']='1'
print('Checking model integrity',flush=True)
ckpt=root/'models/checkpoints/ace_step_1.5_turbo_aio.safetensors'
def verify(path,h):
    with open(path,'rb') as f:
        if hashlib.file_digest(f,'sha256').hexdigest()!=h:raise ValueError('Unrecognized checkpoint '+path.name)
verify(ckpt,'67b0f43aa5c51c840bd0228e6a935d8ff416ec87e5df2fc0637da17a561252bc')
verify(Path(r['separator']),'a004b2790d73ffeaa535db458a1a79b539dfdbafbccc31f275d07e632ebd7816')
import comfy.options
comfy.options.enable_args_parsing()
import nodes,comfy.sd,torch,numpy as np
from comfy_extras.nodes_ace import TextEncodeAceStepAudio15,EmptyAceStep15LatentAudio,ReferenceAudio
from scipy.io import wavfile
from scipy.signal import resample_poly
from hdemucs import hdemucs_high
torch.set_num_threads(5)
seed=r['seed']
torch.manual_seed(seed)
rate,x=wavfile.read('cue.wav')
seconds=len(x)/rate
if not torch.backends.mps.is_available():raise RuntimeError('Metal GPU unavailable')
with torch.inference_mode():
    print('Loading ACE-Step on Metal',flush=True)
    model,clip,vae,_=comfy.sd.load_checkpoint_guess_config(str(ckpt))
    cond=TextEncodeAceStepAudio15.execute(clip,r['tags'],r['lyrics'],seed,round(r['bpm']),seconds,str(r['meter']),r['language'],r['key'],False,2.,.85,.9,0,0.)[0]
    latent=EmptyAceStep15LatentAudio.execute(seconds,1)[0]
    print('Encoding reference',flush=True)
    ref={'samples':vae.encode_tiled(torch.from_numpy(x.copy())[None],tile_y=1,tile_x=1920*750,overlap=1920*50)}
    cue=ReferenceAudio.execute(cond,ref)[0]
    window=nodes.ConditioningSetTimestepRange().set_range
    amount=r['strength']
    positive=window(cue,0.,amount)[0]+window(cond,amount,1.)[0]
    neg=nodes.ConditioningZeroOut().zero_out(positive)[0]
    print('Synthesizing performance',flush=True)
    def sampler_progress(current,total,*args,**kwargs):
        print(f'ACE step {current} of {total}',flush=True)
    import comfy.utils
    comfy.utils.set_progress_bar_global_hook(sampler_progress)
    result=nodes.common_ksampler(model,seed,r['steps'],1.,'euler','simple',positive,neg,latent)[0]
    comfy.utils.set_progress_bar_global_hook(None)
    print('Decoding performance',flush=True)
    out=vae.decode_tiled(result['samples'],tile_x=750,tile_y=1,overlap=50)[0].float().cpu().numpy()
    if not np.isfinite(out).all() or out.std()<.0001:raise ValueError('No usable audio')
    del model,clip,vae
    comfy.model_management.unload_all_models()
    print('Separating vocals',flush=True)
    net=hdemucs_high(['drums','bass','other','vocals'])
    net.load_state_dict(torch.load(r['separator'],map_location='cpu',weights_only=True))
    net.eval()
    x=torch.from_numpy(resample_poly(out,147,160,axis=0).T.copy())
    scale=x.mean(0).std().clamp(min=.0001)
    x=x/scale
    n=x.shape[1];hop=44100*6;pad=44100
    v=torch.zeros_like(x); norm=torch.zeros(n)
    for j in range(0,n,hop):
        lo=max(0,j-pad);hi=min(n,j+hop+pad)
        y=net(x[None,:,lo:hi])[0,3]
        w=torch.ones(hi-lo);l=min(pad,hi-lo)
        if lo>0:w[:l]*=torch.linspace(0,1,l)
        if hi<n:w[-l:]*=torch.linspace(1,0,l)
        v[:,lo:hi]+=y*w;norm[lo:hi]+=w
        print('Separated %d of %d seconds'%(min(n,j+hop)//44100,n//44100),flush=True)
    wavfile.write('isolated.wav',44100,(v*scale/norm).T.numpy())

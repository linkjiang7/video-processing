"""Freeze all input-dependent *dimensions*, never image data, for a lightweight standalone LaMa runtime."""
import argparse
import importlib.util
import tempfile
from pathlib import Path
import numpy as np,onnx as ox,onnxruntime as ort
from onnx import helper as h,numpy_helper as nh


def freeze(src,dest,side):
    obj=ox.load(src)
    g=obj.graph
    tensors={v.name:v for v in g.initializer}
    constant=set(tensors)
    passthrough=set()
    living=[]
    for n in g.node:
        if n.op_type in ('Shape','Size') or (n.op_type not in ('DequantizeLinear','Pad','Conv','ConvTranspose') and all(not k or k in constant for k in n.input)):
            constant.update(n.output)
        else:
            living.append(n)
            passthrough.update(k for k in n.input if k in constant and k not in tensors)
    print('Retained', len(living), 'operators for a',side,'px crop')
    for p in [*g.input,*g.output]:
        for d in p.type.tensor_type.shape.dim[-2:]:d.dim_value=side
    # Collect values for fixed shape arithmetic on dummy images.
    out=[v.name for v in g.output]
    for key in sorted(passthrough):
        g.output.append(h.make_empty_tensor_value_info(key))
    opt=ort.SessionOptions()
    opt.intra_op_num_threads=4
    opt.log_severity_level=3
    opt.enable_mem_pattern=False
    sess=ort.InferenceSession(obj.SerializeToString(),sess_options=opt,providers=['CPUExecutionProvider'])
    feed={'image':np.random.default_rng(1).random((1,3,side,side),dtype='f'),'mask':np.zeros((1,1,side,side),'f')}
    feed['mask'][:,:,side//3:side//2,side//3:side//2]=1
    res=sess.run(None,feed)
    values=dict(zip([k.name for k in g.output],res))
    other=sess.run(sorted(passthrough),{k:1-v for k,v in feed.items()})
    del sess
    if not all(np.array_equal(values[k],v) for k,v in zip(sorted(passthrough),other)):
        raise ValueError('A precomputed tensor still depends on image data')
    del g.output[len(out):]
    del g.value_info[:]
    del g.node[:]
    # Collapse repeated shape constants and table data.
    alias={}
    by_value={}
    for k in sorted(passthrough):
        v=values[k]
        if v.size>=500000: raise ValueError('Unexpected size for shape arithmetic')
        f=v.shape,v.dtype,v.tobytes()
        if f in by_value:
            alias[k]=by_value[f]
        else:
            by_value[f]=k
            tensors[k]=nh.from_array(v,name=k)
    for n in living:
        for i,k in enumerate(n.input):n.input[i]=alias.get(k,k)
    g.node.extend(living)
    needed=set(k for n in living for k in n.input)
    del g.initializer[:]
    g.initializer.extend(tensors[k] for k in sorted(tensors) if k in needed)
    ox.checker.check_model(obj)
    ox.save(obj,dest)
    sess=ort.InferenceSession(str(dest),sess_options=opt,providers=['CPUExecutionProvider'])
    new=sess.run(None,feed)[0]
    if not np.isfinite(new).all() or np.abs(new-res[0]).max()>0.01:
        raise ValueError('Unexpected inference difference')


ROOT = Path(__file__).resolve().parents[1]
CACHE = ROOT/'portable'/'models'
MODEL = CACHE/'LaMa-192.onnx'
EXPECTED = (87902717,'d0608e2f13272a84a83790f7ce6fb94e251fc750411a106e2a927631dc5c6abc')
AAR = (55138794,'d4d50660300ed2c4f38ffdfd5ab5bfa3a22f995f282dda24f42ea3ea55467b49')
ANDROID = ('https://repo.maven.apache.org/maven2/com/microsoft/onnxruntime/'
           'onnxruntime-android/1.31.1/onnxruntime-android-1.31.1.aar')


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--android',action='store_true',help='Also fetch the native inference library')
    parser.add_argument('--check',action='store_true',help='Check existing files without downloading')
    args=parser.parse_args()
    spec=importlib.util.spec_from_file_location('source',ROOT/'scripts'/'prepare-repair.py')
    source=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(source)
    if args.android:
        source.transfer(ANDROID,CACHE/'onnxruntime-android.aar',*AAR,args.check)
    if not source.matches(MODEL,*EXPECTED):
        if args.check:
            raise SystemExit('Missing or invalid portable model')
        source.prepare_windows(False)
        CACHE.mkdir(exist_ok=True,parents=True)
        with tempfile.TemporaryDirectory(dir=CACHE) as td:
            tmp=Path(td)/MODEL.name
            freeze(ROOT/'windows'/'models'/'LaMa.onnx',tmp,192)
            if not source.matches(tmp,*EXPECTED):
                raise SystemExit('Graph digest mismatch. Check the pinned build environment.')
            tmp.replace(MODEL)
    print('Verified',MODEL.name)


if __name__=='__main__':
    main()

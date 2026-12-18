"""Independent checks for the files produced by the offline and APK editions."""
from pathlib import Path
import sys,io,subprocess,statistics,json,tempfile,zipfile
from PIL import Image,ImageChops,ImageStat
here=Path(__file__).resolve().parent
root=here.parent/'windows'
sys.path.insert(0,str(root/'app'))
from media import FF,PROBE,inspect,probe,NO_WIN
def pixel(file,idx):
 args=[FF,'-nostdin','-loglevel','error','-i',str(file),'-vf',f'select=eq(n\\,{idx})','-frames:v','1','-f','image2pipe','-c:v','png','pipe:1']
 return Image.open(io.BytesIO(subprocess.check_output(args,creationflags=NO_WIN))).convert('RGB')
def compare(im1,im2):
 assert im1.size==im2.size
 return statistics.mean(ImageStat.Stat(ImageChops.difference(im1,im2)).mean)
def check_pair(jpg,mov):
 data=probe(mov);v=data['streams'][0]
 m=next(s for s in data['streams'] if s.get('codec_tag_string')=='mebx')
 frame=round(30*float(m['start_time']))
 assert v['codec_name']=='h264' and frame<int(v['nb_frames'])
 err=compare(Image.open(jpg).convert('RGB'),pixel(mov,frame))
 assert err<6,(err,jpg)
 exif=root/'resources'/'exiftool-13.68_64'/'exiftool.exe'
 if exif.exists():
  import shutil
  with tempfile.TemporaryDirectory(dir=here) as td:
   shutil.copy(jpg,Path(td)/'still.JPG');shutil.copy(mov,Path(td)/'clip.MOV')
   tags=json.loads(subprocess.check_output([exif,'-ee','-j','-ContentIdentifier','-StillImageTime','still.JPG','clip.MOV'],cwd=td,stderr=subprocess.DEVNULL,creationflags=NO_WIN))
   assert tags[0]['ContentIdentifier']==tags[1]['ContentIdentifier']==data['format']['tags']['com.apple.quicktime.content.identifier']
   assert tags[1]['StillImageTime']==-1
 print(f'pair {v["width"]}x{v["height"]} frame {frame} of {v["nb_frames"]} at {m["start_time"]}, RGB error {err:.3f}')
def check_zip(file):
 with zipfile.ZipFile(file) as z,tempfile.TemporaryDirectory(dir=here) as td:
  assert z.testzip() is None
  jpg=Path(td)/'test.JPG';mov=Path(td)/'test.MOV'
  for n in z.namelist():
   if n.lower().endswith('.jpg'):jpg.write_bytes(z.read(n))
   if n.lower().endswith('.mov'):mov.write_bytes(z.read(n))
  check_pair(jpg,mov)
def main():
 dst=here/'results';inputs=root/'test'
 assert len(list(dst.iterdir()))==29, 'Expected 29 exported files'
 for t in [0,1]:check_pair(dst/f'live{t}.JPG',dst/f'live{t}.MOV')
 check_zip(here/'exports'/'映匣_视频转实况.zip')
 src=inputs/'样例 01.mp4'
 assert compare(pixel(src,0),pixel(dst/'reverse2.mp4',119))<6
 assert compare(pixel(src,119),pixel(dst/'reverse2.mp4',0))<6
 assert compare(pixel(src,0).transpose(Image.Transpose.FLIP_LEFT_RIGHT).transpose(Image.Transpose.ROTATE_270),pixel(dst/'rotate3.mp4',0))<6
 assert abs(inspect(dst/'speed4.mp4')['duration']-16)<.04
 assert (dst/'videozip5.mp4').stat().st_size<.225*1024*1024
 assert abs(inspect(dst/'trim8.wav')['duration']-1.60)<.002
 for i,file in enumerate(sorted(dst.iterdir())):
  meta=inspect(file)
  if file.name.startswith('privacy'):assert not meta['gps'] and not meta['exif'],meta
  if file.name.startswith('audio') or file.name.startswith('extract'):assert meta['kind']=='audio' and abs(meta['duration']-4)<.12
  if file.name.startswith('shrink'):assert meta['size']<=10240
  if file.name.startswith('stitch'):assert meta['width']==120 and meta['height']==396
  if file.name.startswith('gif'):assert 14<=meta['frames']<=17
 assert compare(Image.open(inputs/'照片 一个.jpg'),Image.open(dst/'privacy19.jpg'))==0
 print('all checks passed for',i+1,'files')
if __name__=='__main__':
 if len(sys.argv)>1:check_zip(Path(sys.argv[1]))
 else:main()

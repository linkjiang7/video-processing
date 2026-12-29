"""Local media engine. All source paths stay read-only."""
from pathlib import Path
from fractions import Fraction
import io, json, math, os, re, shutil, subprocess, sys, tempfile, threading
from PIL import Image, ImageOps, ImageColor, ImageSequence, UnidentifiedImageError
import pillow_heif
import livephoto
import repair
import studio

pillow_heif.register_heif_opener(thumbnails=False)
ROOT = Path(sys.executable).parent if getattr(sys,'frozen',False) else Path(__file__).resolve().parent.parent
BIN = ROOT/'bin'
FF, PROBE = [str(BIN/(name + ('.exe' if os.name=='nt' else ''))) for name in ('ffmpeg','ffprobe')]
NO_WIN = getattr(subprocess,'CREATE_NO_WINDOW',0)
MAX_PIXELS = 90_000_000
STILLS = {'jpg':'JPEG','png':'PNG','webp':'WEBP','heic':'HEIF','avif':'AVIF','bmp':'BMP','tiff':'TIFF','gif':'GIF'}
IMGS = set(STILLS)|{'jpeg','jpe','jfif','tif','heif','ico'}
VIDEOS = set('mp4 mov m4v webm mkv avi mts m2ts ts flv 3gp mpg mpeg wmv vob'.split())
AUDIO = set('mp3 aac m4a oga ogg opus wav aif aiff amr mka flac wma caf ac3 ape alac weba'.split())
TOOLS = dict(live='视频转实况', convert='图片格式转换', shrink='图片压缩', privacy='清除 EXIF', stitch='长图拼接',
             wallpaper='拍立得壁纸', watermark='图片加水印',
             reverse='视频倒放', gif='视频转 GIF', extract='视频提取音频', rotate='镜像与旋转', speed='视频变速',
             videozip='视频压缩', repairImage='图片去水印', repairVideo='视频去水印', audio='音频格式转换', trim='音频裁剪')
TYPES = {k:('image' if k in ['convert','shrink','privacy','stitch','wallpaper','watermark','repairImage'] else 'audio' if k in ['audio','trim'] else 'video') for k in TOOLS}
AENC = {'mp3':'libmp3lame','m4a':'aac','aac':'aac','wav':'pcm_s16le','flac':'flac','ogg':'libvorbis','opus':'libopus'}

class Cancelled(Exception): pass

def number(o,key,default,low,high):
    try: n = float(o.get(key, default))
    except (ValueError, TypeError): raise ValueError('请输入有效数字')
    if not math.isfinite(n) or n<low or n>high:
        raise ValueError(f'参数超出有效范围（{low} ~ {high}）')
    return n

def option(o,key,default,choices):
    v = o.get(key,default)
    if not isinstance(v,str) or v not in choices: raise ValueError('请选择支持的选项')
    return v

def check_image(w,h):
    if w<1 or h<1 or w*h>MAX_PIXELS or max(w,h)>120000:
        raise ValueError('图片像素过多，请缩小尺寸后重试')

def inspect(path):
    ext = path.suffix[1:].lower()
    if not path.is_file() or not path.stat().st_size: raise ValueError('文件不存在或内容为空')
    common = dict(size=path.stat().st_size, ext=ext)
    if ext in IMGS:
        try:
            with Image.open(path) as im:
                if im.format not in STILLS.values() and im.format not in ('ICO','MPO'):
                    raise ValueError('暂不支持此图片格式')
                w,h = im.size
                check_image(w,h)
                tags = im.getexif()
                if tags.get(274,1) in (5,6,7,8): w,h=h,w
                return dict(**common,kind='image',width=w,height=h,frames=getattr(im,'n_frames',1),
                            exif=bool(tags),gps=bool(tags.get(34853)),alpha=('A' in im.getbands() or 'transparency' in im.info))
        except (UnidentifiedImageError,OSError,Image.DecompressionBombError) as e:
            raise ValueError('无法读取图片，请检查文件是否损坏或过大') from e
    if ext not in AUDIO|VIDEOS: raise ValueError('暂不支持此文件类型')
    try:
        data = probe(path)
        v = next((s for s in data['streams'] if s['codec_type']=='video' and not s.get('disposition',{}).get('attached_pic')),None)
        a = next((s for s in data['streams'] if s['codec_type']=='audio'),None)
        if not (v or a): raise ValueError()
        primary = v or a
        duration = float(primary.get('duration') or data['format'].get('duration') or 0)
        if not 0 < duration < 864000: raise ValueError()
        info = dict(**common,kind='video' if v else 'audio',duration=round(duration,5),hasAudio=bool(a),
                    acodec=a.get('codec_name','') if a else '',channels=a.get('channels',0) if a else 0)
        if v:
            w,h = v['width'],v['height']
            rotation=next((x['rotation'] for x in v.get('side_data_list',[]) if 'rotation' in x),0)
            if abs(rotation)%180==90: w,h=h,w
            rate = v.get('avg_frame_rate','0/0')
            if rate=='0/0': rate=v.get('r_frame_rate','30/1')
            fps=float(Fraction(rate)) if rate!='0/0' else 30
            if w*h>40000000 or min(w,h)<1: raise ValueError()
            info.update(width=w,height=h,fps=round(fps or 30,9),vcodec=v.get('codec_name',''),
                        matrix=v.get('color_space',''),hdr=v.get('color_transfer') in ('smpte2084','arib-std-b67'))
        return info
    except (ValueError,KeyError,OSError,subprocess.SubprocessError,ZeroDivisionError) as e:
        raise ValueError('未找到可用的音视频轨道，请检查格式或文件完整性') from e

# No playlist or network protocols are needed to decode the accepted source formats.
SAFE = ['-protocol_whitelist','file,pipe','-format_whitelist',
        'mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,avi,mpegts,mpeg,mpegvideo,flv,asf,ogg,mp3,wav,aac,flac,aiff,amr,caf,ac3,ape,adts,w64,alac']
def probe(path):
    cmd = [PROBE,'-v','error',*SAFE,'-show_entries',
           'stream=index,codec_type,codec_name,channels,width,height,avg_frame_rate,r_frame_rate,duration,nb_frames,color_transfer,color_space,codec_tag_string,start_time:stream_disposition=attached_pic:stream_side_data=rotation:format=duration:format_tags=com.apple.quicktime.content.identifier','-of','json',str(path)]
    return json.loads(subprocess.check_output(cmd,creationflags=NO_WIN,stderr=subprocess.DEVNULL,timeout=35))

def thumb(path,info,time=0):
    if info['kind']=='image':
        with Image.open(path) as im:
            im.draft('RGB',(1100,800))
            im = ImageOps.exif_transpose(im)
            im.thumbnail((1200,900),Image.Resampling.LANCZOS)
            buf=io.BytesIO()
            im.convert('RGBA').save(buf,'PNG')
            return buf.getvalue(),'image/png'
    cmd = [FF,'-nostdin','-loglevel','error','-ss',str(max(0,min(time,info['duration']-.05))),*SAFE,'-i',str(path),
           '-map','0:V:0','-frames:v','1',*vf(info,960,post=['scale=out_color_matrix=bt601:out_range=pc','format=yuvj444p']),
           '-f','image2pipe','-c:v','mjpeg','-q:v','3','pipe:1']
    return subprocess.check_output(cmd,creationflags=NO_WIN,stderr=subprocess.DEVNULL,timeout=30),'image/jpeg'

def open_pixels(path):
    with Image.open(path) as src:
        check_image(*src.size)
        im = ImageOps.exif_transpose(src)
        pixels = im.convert('RGBA' if ('A' in im.getbands() or 'transparency' in im.info) else 'RGB')
        pixels.info.clear()
        return pixels

def photo_white(path, info, item):
    if info['kind'] != 'image':
        raise ValueError('请选择一张图片')
    repair.photo_box(item, info['width'], info['height'])
    with open_pixels(path) as pixels:
        if pixels.size != (info['width'], info['height']):
            raise ValueError('图片尺寸已变化，请重新添加')
        return repair.photo_white(pixels, item)

def opaque(im,color='#ffffff'):
    if im.mode == 'RGB': return im
    bg=Image.new('RGB',im.size,ImageColor.getrgb(color))
    bg.paste(im,mask=im.getchannel('A'))
    return bg

def encode_img(im,out,ext,q,bg='#ffffff'):
    check_image(*im.size)
    opts = {}
    if ext in ('jpg','bmp'): im=opaque(im,bg)
    if ext=='jpg': opts=dict(quality=q,optimize=True,subsampling=0 if q>92 else 2)
    if ext=='webp': opts=dict(quality=q,method=5)
    if ext=='png': opts=dict(optimize=True)
    if ext=='tiff': opts=dict(compression='tiff_deflate')
    if ext=='heic': opts=dict(quality=q,exif=None,xmp=None)
    if ext=='avif': opts=dict(quality=q,speed=6)
    if ext=='gif':
        rgba=im.convert('RGBA')
        im=rgba.convert('RGB').quantize(colors=255)
        mask=rgba.getchannel('A').point(lambda a:255 if a<128 else 0)
        im.paste(255,mask=mask)
        opts=dict(transparency=255,optimize=False)
    im.save(out,STILLS[ext],**opts)

def clean_jpeg(path,out):
    """Copy the compressed scan data for upright JPEGs, omitting APP/COM and trailers."""
    data=path.read_bytes()
    if not data.startswith(b'\xff\xd8'): return False
    result=bytearray(data[:2])
    i=2
    while i<len(data)-1:
        if data[i]!=255: return False
        marker=data[i+1]
        if marker==255: i+=1; continue
        if marker==217:
            result+=b'\xff\xd9'
            out.write_bytes(result)
            return True
        if marker==0 or 208<=marker<=215 or marker==1:
            result+=data[i:i+2]; i+=2; continue
        n=int.from_bytes(data[i+2:i+4],'big')
        if n<2 or i+2+n>len(data): return False
        if not (224<=marker<=239 or marker==254):
            result+=data[i:i+2+n]
        i+=2+n
        if marker==218:
            # Stuffed bytes and restart markers are part of the entropy-coded image.
            end=re.search(rb'\xff(?![\x00\xd0-\xd7])',data[i:])
            if not end: return False
            result+=data[i:i+end.start()]
            i+=end.start()
    return False

def strip(path,out,info,run):
    with Image.open(path) as src:
        if src.format=='JPEG' and src.getexif().get(274,1)==1 and src.mode in ('RGB','L'):
            if clean_jpeg(path,out): return
        if info['frames']>1 and src.format in ('GIF','WEBP','PNG'):
            if src.width*src.height*info['frames']>MAX_PIXELS: raise ValueError('动图过大，无法保留所有帧')
            frames=[]; durations=[]
            for i,fr in enumerate(ImageSequence.Iterator(src)):
                run.tick(i/info['frames'],'清理动图元数据')
                durations.append(fr.info.get('duration',100))
                frame=ImageOps.exif_transpose(fr).convert('RGBA')
                frame.info.clear();frames.append(frame)
            kw = {'disposal':2} if src.format=='GIF' else {}
            frames[0].save(out,src.format,save_all=True,append_images=frames[1:],duration=durations,loop=src.info.get('loop',0),**kw)
            return
        if info['frames']>1: raise ValueError('多页图片请先转换为单张再清理')
    encode_img(open_pixels(path),out,out.suffix[1:],97)

def stitch(items,out,o,run):
    vertical = o.get('direction','v')=='v'
    bg=option(o,'bg','#ffffff',['#ffffff','#101828','#eeeeee','transparent'])
    gap=int(number(o,'gap',0,0,200))
    sizes = [(i['width'],i['height']) if vertical else (i['height'],i['width']) for _,i in items]
    size=int(number(o,'edge',0,0,8192)) or min(x for x,y in sizes)
    dims=[max(1,round(y*size/x)) for x,y in sizes]
    long=sum(dims)+gap*(len(items)-1)
    check_image(size,long)
    if long>65000 and out.suffix=='.jpg': raise ValueError('长边超过 JPEG 限制，请改为 PNG 或缩小尺寸')
    canvas=Image.new('RGBA',(size,long) if vertical else (long,size),(0,0,0,0) if bg=='transparent' else bg)
    pos=0
    for i,(path,info) in enumerate(items):
        run.tick(i/len(items),f'拼接第 {i+1} 张图片')
        im=open_pixels(path).convert('RGBA').resize((size,dims[i]) if vertical else (dims[i],size), Image.Resampling.LANCZOS)
        canvas.alpha_composite(im,(0,pos) if vertical else (pos,0))
        pos+=dims[i]+gap
    encode_img(canvas,out,out.suffix[1:],95)

def process_image(kind,items,out,o,run):
    path,info=items[0]
    if kind=='privacy':
        strip(path,out,info,run)
        with Image.open(out) as test:
            # TIFF keeps its mandatory structural IFD even after all source metadata has been dropped.
            tags=test.getexif()
            if any(t in tags for t in (271,272,34853,34665,37500,306,315,270)) or test.info.get('xmp'):
                raise ValueError('元数据未清理干净，未导出')
        return
    if kind=='stitch': return stitch(items,out,o,run)
    if kind in ('watermark','wallpaper'):
        if kind=='wallpaper':
            pixels=studio.wallpaper(items,o,run,open_pixels)
        else:
            pixels=studio.watermark(open_pixels(path),o,run)
        run.tick(.88,'保存高清 PNG')
        pixels.save(out,'PNG',compress_level=5)
        return
    run.tick(.1,'读取图片')
    im = open_pixels(path)
    if kind=='repairImage':
        if o.get('aiRepair') is True:
            import natural
            natural.photo(im,o,run)
        else:
            repair.image(im,o,run)
        run.tick(.9,'保存修补图片')
        return encode_img(im,out,out.suffix[1:],97)
    edge=int(number(o,'edge',0,0,24000))
    if edge and edge<max(im.size): im.thumbnail((edge,edge),Image.Resampling.LANCZOS)
    q=int(number(o,'quality',82 if kind=='shrink' else 95,5,100))
    bg=option(o,'bg','#ffffff',['#ffffff','#101828'])
    ext=out.suffix[1:]
    target=int(number(o,'target',0,0,102400)*1024) if kind=='shrink' else 0
    if not target:
        run.tick(.45,'编码图片')
        return encode_img(im,out,ext,q,bg)
    for step in range(12):
        run.tick(.2+step*.06,'匹配目标大小')
        lo,hi=min(20,q),q
        best=None
        while lo<=hi:
            run.check()
            mid=(lo+hi)//2
            mem=io.BytesIO()
            encode_img(im,mem,ext,mid,bg)
            if mem.tell()<=target:
                best=mem.getvalue()
                lo=mid+1
            else: hi=mid-1
        if best:
            out.write_bytes(best)
            return
        if min(im.size)<=2: break
        factor=max(.1,min(.85,math.sqrt(target/max(1,mem.tell()))*.95))
        im=im.resize(tuple(max(1,round(x*factor)) for x in im.size),Image.Resampling.LANCZOS)
    raise ValueError('无法限制到指定大小，请调高目标 KB 数')

class Runner:
    def __init__(self,callback=lambda p,s:None, event=None):
        self.callback=callback
        self.event=event or threading.Event()
        self.still_memo = None
        self.proc=None
    def check(self):
        if self.event.is_set(): raise Cancelled()
    def tick(self,fraction,text):
        self.check()
        self.callback(max(0,min(fraction,1)),text)
    def cancel(self):
        self.event.set()
        proc=self.proc
        if proc and proc.poll() is None:
            try: proc.kill()
            except OSError: pass
    def ff(self,args,seconds,label='正在处理',start=0,end=1,cwd=None):
        self.tick(start,label)
        cmd=[FF,'-hide_banner','-nostdin','-loglevel','error','-nostats','-progress','pipe:1','-y','-filter_threads','4',*map(str,args)]
        with tempfile.TemporaryFile() as log:
            p = self.proc = subprocess.Popen(cmd,stdout=subprocess.PIPE,stderr=log,stdin=subprocess.DEVNULL,cwd=cwd,creationflags=NO_WIN)
            try:
                self.check()
                for line in p.stdout:
                    self.check()
                    if line.startswith(b'out_time_us='):
                        try: t=int(line.split(b'=')[1])/1000000
                        except ValueError: continue
                        self.tick(start+(end-start)*max(0,min(.995,t/max(.001,seconds))),label)
                p.wait()
                self.check()
                if p.returncode:
                    log.seek(0)
                    msg=log.read(4000).decode('utf8','replace')
                    if 'No space left' in msg: raise ValueError('磁盘可用空间不足，请更换导出目录或清理空间')
                    if 'Permission denied' in msg: raise ValueError('文件被占用或没有写入权限')
                    if 'matches no streams' in msg: raise ValueError('没有找到需要的音频或视频轨道')
                    raise ValueError('编码失败，请检查文件或更换参数。'+(' '.join(msg.splitlines())[:230] or '文件格式不兼容'))
            finally:
                if p.poll() is None:
                    p.kill();p.wait()
                p.stdout.close()
                self.proc=None
        self.tick(end,label)

def source(path,start=None,span=None):
    opts=['-ss',f'{start:.7f}'] if start else []
    if span: opts+=['-t',f'{span:.7f}']
    return [*opts,*SAFE,'-i',path]

CLEAN=['-map_metadata','-1','-map_chapters','-1','-sn','-dn']
FAST=['-movflags','+faststart']
VIDEO=['-map','0:V:0']
A_MAP=['-map','0:a:0']
AAC=['-c:a','aac','-b:a','160k','-ac','2','-ar','48000']
def vcodec(crf=19,preset='veryfast'):
    return ['-c:v','libx264','-threads:v','6','-preset',preset,'-pix_fmt','yuv420p']+(['-crf',str(crf)] if crf else [])

def vf(info,edge=0,pre=None,post=None):
    filters=list(pre or [])
    if edge:
        filters += [f"scale=w='min(iw,{edge})':h='min(ih,{edge})':force_original_aspect_ratio=decrease:force_divisible_by=2:flags=lanczos"]
    else:
        filters+=['pad=ceil(iw/2)*2:ceil(ih/2)*2']
    if info.get('hdr'):
        filters.extend(['zscale=t=linear:npl=100','format=gbrpf32le','zscale=p=bt709','tonemap=tonemap=hable:desat=0','zscale=t=bt709:m=bt709:r=tv','format=yuv420p'])
    return ['-vf',','.join(filters+list(post or []))]

def time_span(info,o,default=None):
    total=info['duration']
    start=number(o,'start',0,0,total)
    end=number(o,'end',min(total,start+default) if default else total,0,total+.05)
    if min(total,end)-start<.04: raise ValueError('请将结束时间设在开始时间之后')
    return start,min(total,end)-start

def to_live(path,info,out,o,run):
    start,span=time_span(info,o,3)
    if span>3.005: raise ValueError('请截取不超过 3 秒的片段')
    fps=30
    audio=info['hasAudio'] and o.get('sound',True)
    cover=number(o,'cover',start+span/2,start,start+span+.05)
    edge=int(number(o,'edge',1920,320,3840))
    mov=out.with_suffix('.MOV')
    aopts=[*A_MAP,*AAC] if audio else ['-an']
    run.ff([*source(path,start,span),*VIDEO,*aopts,*CLEAN,*vf(info,edge,post=['setpts=PTS-STARTPTS','fps=30:start_time=0','setsar=1']),
            *vcodec(16),'-video_track_timescale','600','-movie_timescale','600','-f','mov',mov],
           span,'生成实况视频',0,.75)
    video=probe(mov)['streams'][0]
    frames=int(video.get('nb_frames') or 0)
    if not frames: raise ValueError('选取的片段没有足够的画面，请延长片段')
    frame=max(0,min(frames-1,math.floor((cover-start)*fps+.500001)))
    # JPEG viewers assume a full-range BT.601 matrix even if the H.264 clip uses BT.709.
    cover_filter=f'select=eq(n\\,{frame}),scale=out_color_matrix=bt601:out_range=pc,format=yuvj444p'
    run.ff([*source(mov),*VIDEO,'-an',*CLEAN,'-vf',cover_filter,'-frames:v','1','-q:v','1','-update','1',out],
           span,'提取封面',.75,.92)
    uid=livephoto.pair(out,mov,frame)
    check=probe(mov)
    meta=next((s for s in check['streams'] if s.get('codec_tag_string')=='mebx'),None)
    if (check.get('format',{}).get('tags',{}).get('com.apple.quicktime.content.identifier') != uid
            or not meta or abs(float(meta['start_time'])-frame/fps)>.002):
        raise ValueError('配对元数据校验失败，请重新导出')
    run.tick(1,'实况配对校验通过')
    return [out,mov]

def gif_video(path,info,out,o,run):
    start,span=time_span(info,o,5)
    if span>60.001: raise ValueError('请截取 60 秒以内的 GIF')
    edge=int(number(o,'edge',540,100,1440))
    rate=int(number(o,'fps',12,1,30))
    colors=int(number(o,'colors',256,32,256))
    # Two passes keep palette generation from buffering the entire uncompressed animation.
    palette=out.parent/'palette.png'
    args=[*source(path,start,span),'-an',*CLEAN]
    filters=vf(info,edge,pre=[f'fps={rate}'])[1]
    run.ff([*args,*VIDEO,'-vf',filters+f',palettegen=max_colors={colors}:stats_mode=diff','-frames:v','1','-update','1',palette],
           span,'分析 GIF 色彩',0,.38)
    run.ff([*source(path,start,span),'-i',palette,*CLEAN,'-an','-filter_complex_threads','4',
            '-filter_complex',f'[0:V:0]{filters}[x];[x][1:v]paletteuse=dither=sierra2_4a:diff_mode=rectangle[g]','-map','[g]',
            '-loop','0' if o.get('loop',True) else '-1',out],span,'生成 GIF',.38,1)

def audio_file(kind,path,info,out,o,run):
    if not info['hasAudio']: raise ValueError('这段视频没有音轨，无法提取音频')
    start,span=time_span(info,o) if kind=='trim' else (0,info['duration'])
    ext=out.suffix[1:]
    bitrate=int(number(o,'bitrate',192,48,320))
    af=[]
    fade=min(number(o,'fade',0,0,10),span/2) if kind=='trim' else 0
    if fade:
        af=[f'afade=t=in:st=0:d={fade}',f'afade=t=out:st={span-fade}:d={fade}']
    opts=['-c:a',AENC[ext]]
    if ext not in ('wav','flac'):
        if info.get('channels',2)>2: opts+=['-ac','2']
        if ext=='ogg': opts+=['-q:a',str(min(9,max(1,round(bitrate/32-1))))]
        else: opts+=['-b:a',str(bitrate)+'k']
        opts+=['-ar','48000' if ext=='opus' else '44100']
    if af: opts+=['-af',','.join(af)]
    run.ff([*source(path,start,span),*A_MAP,'-vn',*CLEAN,*opts,out],span,'正在裁剪音频' if kind=='trim' else '导出音频')

def reversed_video(path,info,out,o,run):
    length=info['duration']
    audio=info['hasAudio'] and o.get('sound',True)
    rate=max(1,min(120,info['fps']))
    # Estimate a 300 MiB decoded video buffer per segment. Reverse each segment and
    # then concatenate in reverse order, encoding AAC just once at the very end.
    step=max(1,int(300*1024*1024/(info['width']*info['height']*3)))
    frames=max(1,round(length*rate))
    step=min(step,max(1,round(40*rate)))
    count=math.ceil(frames/step)
    if count==1:
        ao = [*A_MAP,'-af','areverse,asetpts=PTS-STARTPTS',*AAC] if audio else ['-an']
        return run.ff([*source(path),*VIDEO,*ao,*CLEAN,*vf(info,post=['reverse','setpts=PTS-STARTPTS']),
                       *vcodec(),*FAST,out],length,'倒放画面和声音' if audio else '倒放画面')
    pieces=[]
    for i in range(count):
        start=i*step/rate
        end=(i+1)*step/rate if i<count-1 else length
        chunk=out.parent/f'part{i:06d}.mkv'
        opts=[*A_MAP,'-af','areverse,asetpts=PTS-STARTPTS','-c:a','pcm_s16le'] if audio else ['-an']
        run.ff([*source(path,start,end-start),*VIDEO,*opts,*CLEAN,*vf(info,post=['reverse','setpts=PTS-STARTPTS']),
                *vcodec(),chunk],end-start,f'分段倒放 {i+1} / {count}',.90*i/count,.90*(i+1)/count)
        pieces.append((chunk.name,end-start))
    listing=out.parent/'order.txt'
    # Override Matroska millisecond rounding so chunk durations do not accumulate drift.
    listing.write_text(''.join(f"file '{chunk}'\nduration {span:.8f}\n" for chunk,span in reversed(pieces)),encoding='ascii')
    run.ff(['-f','concat','-safe','1','-i',listing,*VIDEO,'-c:v','copy',*([*A_MAP,*AAC] if audio else ['-an']),*CLEAN,*FAST,out],
           length,'合并倒放片段',.9,1)

def video_file(kind,path,info,out,o,run):
    seconds=info['duration']
    audio=info['hasAudio'] and o.get('sound',True)
    pre=[];post=[];af=[]
    edge=0;crf=18
    if kind=='repairVideo':
        if o.get('aiRepair') is True:
            import natural
            return natural.video(path,info,out,o,run)
        w,h=info['width'],info['height']
        # Pad odd input sizes to even for H.264. 4:4:4 preserves one-pixel selections.
        initial=vf(info,pre=['format=yuv444p'] if not info.get('hdr') else [])[1]
        # A dozen overlapping intervals can exceed the Windows command-line limit.
        # Store the generated numeric graph in the job's own temporary directory.
        graph=out.with_suffix('.filters')
        graph.write_text(repair.video_graph(o,w,h,seconds,initial,graph.parent),encoding='ascii')
        ao=[*A_MAP,*AAC] if audio else ['-an']
        return run.ff([*source(Path(path).resolve()),*CLEAN,'-filter_complex_threads','3','-/filter_complex',graph.resolve(),
                       '-map','[cleaned]',*ao,*vcodec(18),*FAST,out.resolve()],seconds,'按时间段修补视频',cwd=out.parent)
    if kind=='rotate':
        rotation=option(o,'angle','90',['0','90','180','270'])
        mirror=option(o,'mirror','none',['none','h','v'])
        if mirror!='none': pre.append('hflip' if mirror=='h' else 'vflip')
        pre += {'90':['transpose=clock'],'180':['hflip','vflip'],'270':['transpose=cclock'],'0':[]}[rotation]
    if kind=='speed':
        speed=number(o,'speed',2,.125,8)
        seconds/=speed
        pre=['settb=AVTB',f'setpts=(PTS-STARTPTS)/{speed}']
        rate=min(60,max(1,info['fps']))
        post=[f'fps={rate}:round=near']
        while speed>2:
            af.append('atempo=2');speed/=2
        while speed<.5:
            af.append('atempo=0.5');speed*=2
        af.append(f'atempo={speed}')
    target=0
    if kind=='videozip':
        crf=int(number(o,'crf',27,16,42))
        edge=int(number(o,'edge',0,0,7680))
        target=number(o,'target',0,0,102400)
    aopts=[*A_MAP,*AAC] if audio else ['-an']
    if af and audio: aopts+=['-af',','.join(af)]
    args=[*source(path),*VIDEO,*CLEAN,*vf(info,edge,pre,post)]
    if target:
        total=target*1024*1024*8/seconds/1000
        ab=min(128,max(48,int(total*.18))) if audio else 0
        vb=int(total*.94-ab-6)
        if vb<65: raise ValueError('目标太小，无法容纳这段视频，请增加 MB 数')
        if audio: aopts=[*A_MAP,'-ac','2','-c:a','aac','-b:a',f'{ab}k']
        common=[*args,*vcodec(None,'medium'),'-b:v',str(vb)+'k','-passlogfile','rate']
        run.ff([*common,'-pass','1','-an','-f','null',os.devnull],seconds,'第一遍 · 分析画面',0,.37,out.parent)
        run.ff([*common,'-pass','2',*aopts,*FAST,out],seconds,'第二遍 · 按大小压缩',.37,1,out.parent)
    else:
        run.ff([*args,*vcodec(crf,'medium' if kind=='videozip' else 'veryfast'),*aopts,*FAST,out],seconds,
               {'rotate':'调整画面方向','speed':'调整播放速度','videozip':'压缩视频'}[kind])

def extension(kind,o,info):
    if kind in ('watermark','wallpaper'): return 'png'
    if kind=='repairImage': return option(o,'format','png',['png','jpg','webp'])
    if kind=='convert': return option(o,'format','jpg',STILLS)
    if kind=='stitch': return option(o,'format','png',['png','jpg','webp'])
    if kind=='shrink': return option(o,'format','jpg',['jpg','webp'])
    if kind=='privacy':
        ext=info['ext']
        return {'heif':'heic','jpeg':'jpg','jfif':'jpg','jpe':'jpg','tif':'tiff','ico':'png'}.get(ext,ext)
    if kind in ['audio','trim','extract']: return option(o,'format','mp3',AENC)
    return {'live':'JPG','gif':'gif'}.get(kind,'mp4')

def clean_name(name):
    value=re.sub(r'[\x00-\x1f\\/:*?"<>|%#]','_',name).strip(' .')[:64] or '媒体'
    if value.upper().split('.')[0] in ['CON','PRN','AUX','NUL',*[f'COM{i}' for i in range(10)],*[f'LPT{i}' for i in range(10)]]:
        value='_'+value
    return value

def process(kind,items,o,dest,run):
    if kind not in TOOLS or not items: raise ValueError('请先添加文件')
    if kind=='watermark' and len(items)!=1: raise ValueError('加水印一次处理 1 张图片')
    if kind=='stitch' and len(items)<2: raise ValueError('拼接至少需要 2 张图片')
    if kind in ('repairImage','repairVideo') and len(items)!=1: raise ValueError('去水印每次处理一个文件')
    if any(i['kind']!=TYPES[kind] for _,i in items): raise ValueError('文件类型与所选工具不符')
    path,info=items[0]
    dest.mkdir(parents=True,exist_ok=True)
    if not dest.is_dir(): raise ValueError('无法创建导出目录')
    ext=extension(kind,o,info)
    name=clean_name(Path(info.get('name',path.name)).stem)+'_'+('实况' if kind=='live' else TOOLS[kind].replace(' ',''))
    with tempfile.TemporaryDirectory(dir=dest,prefix='.yingxia-') as td:
        run.tick(0,'准备处理')
        out=Path(td)/('media.'+ext)
        outputs=[out]
        if info['kind']=='image': process_image(kind,items,out,o,run)
        elif kind in ('extract','trim','audio'): audio_file(kind,path,info,out,o,run)
        elif kind=='live': outputs=to_live(path,info,out,o,run)
        elif kind=='gif': gif_video(path,info,out,o,run)
        elif kind=='reverse': reversed_video(path,info,out,o,run)
        else: video_file(kind,path,info,out,o,run)
        run.check()
        for file in outputs:
            if not file.is_file() or file.stat().st_size==0:
                raise ValueError('没有生成有效内容，请换一个时间范围重试')
            if file.suffix[1:].lower() in IMGS:
                with Image.open(file) as img: img.verify()
            elif kind!='live':
                content=inspect(file)
                if content['kind']!=('audio' if kind in ('extract','trim','audio') else 'video'):
                    raise ValueError('输出文件检查失败')
        run.tick(1,'保存结果')
        # The whole Live Photo pair becomes visible in a single directory rename.
        for n in range(1,10000):
            stem=name if n==1 else f'{name} ({n})'
            final=dest/(stem if kind=='live' else stem+'.'+ext)
            if final.exists(): continue
            try:
                if kind=='live':
                    pairdir=Path(td)/'pair'
                    pairdir.mkdir(exist_ok=True)
                    for f in outputs:
                        if f.exists(): f.rename(pairdir/(name+f.suffix))
                    pairdir.rename(final)
                    return [final/(name+f.suffix) for f in outputs]
                out.rename(final)
                return [final]
            except FileExistsError: continue
        raise ValueError('同名文件过多，请更换导出目录')

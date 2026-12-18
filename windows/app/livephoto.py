"""Create a JPEG / QuickTime Live Photo pair, without copying source metadata."""
import struct
import uuid
import piexif

def words(*args):
    return struct.pack('>' + 'I'*len(args), *args)

def atom(kind, *parts):
    body = b''.join(parts)
    tag = words(kind) if isinstance(kind, int) else kind.encode('ascii')
    return words(8 + len(body)) + tag + body

def children(buf):
    offset = 0
    while offset < len(buf):
        size, tag = struct.unpack_from('>I4s', buf, offset)
        if size < 8 or offset + size > len(buf):
            raise ValueError('MOV 数据块不完整')
        yield tag, buf[offset+8:offset+size]
        offset += size

def movie_meta(uid):
    keys = [
        ('content.identifier', 1, uid),
        ('live-photo.auto', 22, b'\x01'),
        ('full-frame-rate-playback-intent', 21, b'\x01'),
    ]
    names = atom('keys', words(0,len(keys)), *[
        atom('mdta', b'com.apple.quicktime.' + key.encode()) for key,_,_ in keys])
    values = atom('ilst', *[
        atom(i, atom('data', words(t,0), val)) for i,(_,t,val) in enumerate(keys,1)])
    return atom('meta', atom('hdlr',words(0,0),b'mdta',words(0,0,0),b'\0'),names,values)

def still_track(track_id, video_id, timescale, position, offset):
    # One signed-byte sample in an mebx track. The first edit is an empty delay.
    matrix = words(65536,0,0, 0,65536,0, 0,0,1073741824)
    header = atom('tkhd',words(15,0,0,track_id,0,position+1,0,0,0,0),matrix,words(0,0))
    edits = [words(1,0,65536)]
    if position:
        edits.insert(0, words(position,0xffffffff,65536))
    timeline = atom('edts',atom('elst',words(0,len(edits)),*edits))
    ref = atom('tref',atom('cdsc',words(video_id)))
    media_header = atom('mdhd',words(0,0,0,timescale,1,0))
    handler = atom('hdlr',words(0),b'mhlrmetaappl',words(0,0),b'\x0fCore Media Meta')
    generic = atom('gmhd',atom('gmin',words(0,0x00408000,0x80008000,0)))
    data = atom('hdlr',words(0),b'dhlralisappl',words(0,0),b'\x0cData Handler')
    dinf = atom('dinf',atom('dref',words(0,1),atom('alis',words(1))))
    key = atom(1,atom('keyd',b'mdtacom.apple.quicktime.still-image-time'),atom('dtyp',words(0,65)))
    description = atom('mebx',words(0,1),atom('keys',key))
    stbl = atom('stbl',atom('stsd',words(0,1),description),
                atom('stts',words(0,1,1,1)),atom('stsc',words(0,1,1,1,1)),
                atom('stsz',words(0,9,1)),atom('stco',words(0,1,offset)))
    media = atom('mdia',media_header,handler,atom('minf',generic,data,dinf,stbl))
    return atom('trak', header,timeline,ref,media)

def pair(jpeg, mov, frame, fps=30):
    uid = str(uuid.uuid4()).upper().encode('ascii')
    maker = b'Apple iOS\x00\x00\x01MM' + struct.pack('>HHHIII',1,17,2,len(uid)+1,32,0) + uid + b'\x00'
    exif = piexif.dump({'0th': {271:b'Apple',274:1},'Exif':{37500:maker}})
    piexif.insert(exif, str(jpeg))
    # The MOV was produced locally, without faststart. Replace only the trailing
    # moov, keeping the original media data offsets and encoded streams intact.
    buf = mov.read_bytes()
    atoms = list(children(buf))
    if atoms[-1][0] != b'moov':
        raise ValueError('无法写入实况标记，请重试')
    before = buf[:len(buf)-len(atoms[-1][1])-8]
    original = list(children(atoms[-1][1]))
    header = dict(original)[b'mvhd']
    if header[0] != 0:
        raise ValueError('不支持此 MOV 时间格式')
    scale,duration = struct.unpack_from('>II',header,12)
    ids = [struct.unpack_from('>I',dict(children(t))[b'tkhd'],12)[0] for key,t in original if key==b'trak']
    tid = max(ids)+1
    position = max(0, min(duration-1, round(frame*scale/fps)))
    body = [atom('mvhd',header[:-4],words(tid+1))]
    body.extend(atom(tag.decode(),val) for tag,val in original if tag not in (b'mvhd',b'udta',b'meta'))
    body.extend([still_track(tid,ids[0],scale,position,len(before)+8),movie_meta(uid)])
    mov.write_bytes(before + atom('mdat',atom(1,b'\xff')) + atom('moov',*body))
    if piexif.load(str(jpeg))['Exif'][37500][32:-1] != uid:
        raise ValueError('实况标记校验失败')
    return uid.decode()

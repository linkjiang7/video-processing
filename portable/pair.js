/* Per-pair Apple MakerNote, movie-level metadata, and a one-sample mebx timing track.
   The muxer writes an ordinary non-fragmented MOV with the moov at the end. */
'use strict';
const makePair = (() => {
 const enc=new TextEncoder(), utf=x=>enc.encode(x), dec=new TextDecoder();
 function concat(...parts){
  const dst=new Uint8Array(parts.reduce((n,p)=>n+p.byteLength,0));
  let pos=0;
  for(const p of parts){dst.set(p,pos);pos+=p.byteLength}
  return dst
 }
 function words(...v){
  const buf=new Uint8Array(v.length*4),view=new DataView(buf.buffer);
  v.forEach((n,i)=>view.setUint32(i*4,n));
  return buf
 }
 function shorts(...v){
  const buf=new Uint8Array(v.length*2),view=new DataView(buf.buffer);
  v.forEach((n,i)=>view.setUint16(i*2,n));
  return buf
 }
 const uint=(data,n)=>new DataView(data.buffer,data.byteOffset,data.byteLength).getUint32(n);
 const tag=(k,...chunks)=>concat(words(8+chunks.reduce((n,x)=>n+x.length,0)),typeof k==='number'?words(k):utf(k),...chunks);
 function parse(data){
  let p=0,list=[];
  while(p<data.length){
   const len=uint(data,p);
   if(len<8||p+len>data.length)throw Error('不兼容的 MOV 文件');
   list.push({key:dec.decode(data.subarray(p+4,p+8)),val:data.subarray(p+8,p+len),full:data.subarray(p,p+len),offset:p});
   p+=len
  }
  return list
 }
 function timed(id,vid,scale,point,offset){
  const matrix=words(65536,0,0,0,65536,0,0,0,1073741824);
  const tk=tag('tkhd',words(15,0,0,id,0,point+1,0,0,0,0),matrix,words(0,0));
  const edits=[words(1,0,65536)];
  if(point)edits.unshift(words(point,0xffffffff,65536));
  const edit=tag('edts',tag('elst',words(0,edits.length),...edits));
  const ref=tag('tref',tag('cdsc',words(vid)));
  const mh=tag('mdhd',words(0,0,0,scale,1,0));
  const hand=tag('hdlr',words(0),utf('mhlrmetaappl'),words(0,0),utf('\x0fCore Media Meta'));
  const generic=tag('gmhd',tag('gmin',words(0,0x00408000,0x80008000,0)));
  const data=tag('hdlr',words(0),utf('dhlralisappl'),words(0,0),utf('\x0cData Handler'));
  const dinf=tag('dinf',tag('dref',words(0,1),tag('alis',words(1))));
  const key=tag(1,tag('keyd',utf('mdtacom.apple.quicktime.still-image-time')),tag('dtyp',words(0,65)));
  const stbl=tag('stbl',
   tag('stsd',words(0,1),tag('mebx',words(0,1),tag('keys',key))),
   tag('stts',words(0,1,1,1)),tag('stsc',words(0,1,1,1,1)),
   tag('stsz',words(0,9,1)),tag('stco',words(0,1,offset)));
  return tag('trak',tk,edit,ref,tag('mdia',mh,hand,tag('minf',generic,data,dinf,stbl)))
 }
 function meta(uid){
  const keys=['content.identifier','live-photo.auto','full-frame-rate-playback-intent'];
  const names=tag('keys',words(0,3),...keys.map(x=>tag('mdta',utf('com.apple.quicktime.'+x))));
  const values=tag('ilst',tag(1,tag('data',words(1,0),utf(uid))),
    tag(2,tag('data',words(22,0),Uint8Array.of(1))),tag(3,tag('data',words(21,0),Uint8Array.of(1))));
  return tag('meta',tag('hdlr',words(0,0),utf('mdta'),words(0,0,0),Uint8Array.of(0)),names,values)
 }
 function picture(jpg,uid){
  const maker=concat(utf('Apple iOS\0\0\x01MM'),shorts(1,17,2),words(37,32,0),utf(uid+'\0'));
  const exif=concat(utf('Exif\0\0MM'),shorts(42),words(8),shorts(3),
   shorts(0x010f,2),words(6,50),shorts(0x0112,3),words(1),shorts(1,0),
   shorts(0x8769,4),words(1,56),words(0),utf('Apple\0'),
   shorts(1,0x927c,7),words(maker.length,74),words(0),maker);
  return concat(shorts(0xffd8,0xffe1,exif.length+2),exif,jpg.subarray(2))
 }
 return function(jpg,mov,frame){
  const random=crypto.getRandomValues(new Uint8Array(16));random[6]=(random[6]&15)|64;random[8]=(random[8]&63)|128;
  const uid=Array.from(random,(n,i)=>([4,6,8,10].includes(i)?'-':'')+n.toString(16).padStart(2,'0')).join('').toUpperCase();
  const top=parse(mov),movie=top[top.length-1];
  if(movie.key!=='moov')throw Error('找不到实况视频索引');
  const atoms=parse(movie.val),header=atoms.find(x=>x.key==='mvhd').val;
  if(header[0])throw Error('视频时间格式不兼容');
  const scale=uint(header,12),duration=uint(header,16);
  const ids=atoms.filter(x=>x.key==='trak').map(x=>uint(parse(x.val).find(a=>a.key==='tkhd').val,12));
  const id=Math.max(...ids)+1,point=Math.min(duration-1,Math.round(frame*scale/30));
  const copy=atoms.filter(x=>!['mvhd','udta','meta'].includes(x.key)).map(x=>x.full);
  const moov=tag('moov',tag('mvhd',header.subarray(0,-4),words(id+1)),...copy,
    timed(id,ids[0],scale,point,movie.offset+8),meta(uid));
  const result=concat(mov.subarray(0,movie.offset),tag('mdat',tag(1,Uint8Array.of(255))),moov);
  return [picture(jpg,uid),result]
 }
})();

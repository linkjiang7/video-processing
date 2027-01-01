// Photo-only repeated texture pass. A pattern must agree globally and on
// both visible patches near the hole. Stop at ambiguous foreground edges.
function refineRepeated(p,rgba){
 const {w,h,holes,write}=p;
 if(w*h>150000||w*h<180)return;
 let count=0;
 for(let i=0;i<w*h;i++){
  if(holes[i]!==write[i]||rgba[4*i+3]!==255)return;
  if(write[i]&&++count>40000)return
 }
 if(count<16)return;
 const size=w*h, dx=new Float32Array(size),dy=new Float32Array(size);
 const visible=new Uint8Array(size),energy=new Float32Array(size);
 const value=new Float32Array(size),list=[],targets=[];
 let total=0;
 for(let i=0;i<size;i++){
  if(write[i]){targets.push(i);continue}
  const j=4*i;
  value[i]=.25*rgba[j]+.60*rgba[j+1]+.15*rgba[j+2];
  if(i<w||!(i%w)||holes[i-w]||holes[i-1])continue;
  visible[i]=1;
  dx[i]=Math.max(-48,Math.min(48,value[i]-value[i-1]));
  dy[i]=Math.max(-48,Math.min(48,value[i]-value[i-w]));
  total+=energy[i]=dx[i]*dx[i]+dy[i]*dy[i];list.push(i)
 }
 if(list.length<180||total<24*list.length)return;
 const limit=Math.min(64,Math.floor(Math.min(h,w)/2));
 if(limit<6)return;
 // A deterministic, stratified sample ranks translations. Re-score every
 // candidate with the full set of jointly visible pixels before use.
 let seed=133;
 const step=Math.max(1,list.length/512),probes=[];
 for(let k=0;k<list.length;k+=step){
  seed=(Math.imul(seed,1664525)+1013904223)>>>0;
  probes.push(list[Math.min(list.length-1,Math.floor(k+(seed/4294967296)*step))])
 }
 function check(u,v,ids){
  let sum=0,norm=0,hits=0;
  const shift=v*w+u;
  for(let z=0;z<ids.length;z++){
   const i=ids[z],j=i+shift,x=i%w+u;
   if(x<0||x>=w||j<0||j>=size||!visible[j])continue;
   hits++;sum+=dx[i]*dx[j]+dy[i]*dy[j];norm+=energy[i]+energy[j]
  }
  if(hits<ids.length*.38||norm<.5*total*ids.length/list.length)return 0;
  return 2*sum/norm
 }
 const ranked=[];
 for(let v=0;v<=limit;v++)for(let u=v?-limit:1;u<=limit;u++){
  const squared=u*u+v*v;
  if(squared<4||squared>limit*limit)continue;
  const score=check(u,v,probes),length=Math.sqrt(squared);
  if(score>.44)ranked.push({u,v,length,score:score-.002*length})
 }
 ranked.sort((a,b)=>b.score-a.score);
 const exact=[];
 for(const item of ranked.slice(0,36)){
  const score=check(item.u,item.v,list);
  if(score>=.56)exact.push({...item,score:score-.002*item.length})
 }
 exact.sort((a,b)=>b.score-a.score);
 const shifts=[];
 for(const item of exact){
  if(shifts.every(s=>(s.u-item.u)**2+(s.v-item.v)**2>=9))shifts.push(item);
  if(shifts.length===7)break
 }
 if(!shifts.length)return;
 const stride=w+1,tableSize=stride*(h+1);
 const table=new Float64Array(tableSize);
 const corners=new Int32Array(count*4);
 for(let y=0;y<h;y++){
  let n=0;
  for(let x=0;x<w;x++){
   n+=1-holes[y*w+x];
   table[(y+1)*stride+x+1]=n+table[y*stride+x+1]
  }
 }
 for(let z=0;z<count;z++){
  const i=targets[z],x=i%w,y=Math.floor(i/w);
  for(const radius of [10,16,23,30]){
   const a=Math.max(x-radius,0),b=Math.min(x+radius+1,w);
   const c=stride*Math.max(y-radius,0),d=stride*Math.min(y+radius+1,h);
   if(radius===30||table[d+b]-table[c+b]-table[d+a]+table[c+a]>=150){
    corners[4*z]=d+b;corners[4*z+1]=c+b;corners[4*z+2]=d+a;corners[4*z+3]=c+a;break
   }
  }
 }
 // Local integral statistics for a shift, reused instead of storing a
 // full candidate frame for each displacement.
 const F=10,field=new Float32Array(F*tableSize),line=new Float64Array(F),local=new Float64Array(F);
 const votes=new Float64Array(count*11);
 for(const s of shifts)for(const sign of [-1,1]){
  const u=s.u*sign,v=s.v*sign,shift=v*w+u;
  for(let y=0;y<h;y++){
   line.fill(0);
   for(let x=0;x<w;x++){
    const i=y*w+x,j=i+shift;
    if(x+u>=0&&x+u<w&&j>=0&&j<size&&!holes[i]&&!holes[j]){
     const k=4*i,m=4*j;
     const r=rgba[k]-rgba[m],g=rgba[k+1]-rgba[m+1],b=rgba[k+2]-rgba[m+2];
     const a=(rgba[k]+rgba[k+1]+rgba[k+2])/3;
     line[0]++;line[1]+=a;line[2]+=a*a;
     line[3]+=r;line[4]+=g;line[5]+=b;
     line[6]+=(r*r+g*g+b*b)/3;line[7]+=(Math.abs(r)+Math.abs(g)+Math.abs(b))/3;
     if(visible[i]&&visible[j]){
      line[8]+=(energy[i]+energy[j])/2;line[9]+=dx[i]*dx[j]+dy[i]*dy[j]
     }
    }
    const base=(y*stride+x+1)*F;
    for(let f=0;f<F;f++)field[base+stride*F+f]=line[f]+field[base+f]
   }
  }
  for(let z=0;z<count;z++){
   const i=targets[z],j=i+shift,x=i%w;
   if(j<0||j>=size||x+u<0||x+u>=w||holes[j])continue;
   const a=F*corners[4*z],b=F*corners[4*z+1],c=F*corners[4*z+2],d=F*corners[4*z+3];
   for(let f=0;f<F;f++)local[f]=field[a+f]-field[b+f]-field[c+f]+field[d+f];
   const n=local[0];
   if(n<=30)continue;
   for(let k=1;k<F;k++)local[k]/=n;
   const power=local[8],agree=local[9]/Math.max(1,power);
   if(power<32||agree<.36)continue;
   const error=Math.sqrt(Math.max(0,local[6]-(local[3]**2+local[4]**2+local[5]**2)/3));
   const contrast=Math.sqrt(Math.max(0,local[2]-local[1]**2));
   const confidence=Math.min(1,(n-30)/86)*Math.min(1,(power-32)/44)*Math.min(1,(agree-.36)/.5)/
      ((1+(error/(3+.14*contrast))**4)*(1+(local[7]/24)**4));
   const weight=confidence*confidence/(1+.015*(Math.abs(u)+Math.abs(v)));
   const q=z*11;
   votes[q]+=weight;votes[q+1]=Math.max(votes[q+1],weight);votes[q+2]=Math.max(votes[q+2],confidence);
   votes[q+3]+=u*weight/s.length;votes[q+4]+=v*weight/s.length;
   for(let channel=0;channel<3;channel++){
    const candidate=rgba[4*j+channel]+Math.max(-13,Math.min(13,local[3+channel]));
    votes[q+5+channel]+=candidate*weight;
    votes[q+8+channel]+=candidate*candidate*weight
   }
  }
 }
 let coverage=0;
 for(let z=0;z<count;z++){
  const q=z*11,s=votes[q];
  if(s<=votes[q+1]){votes[q+2]=0;continue}
  let varSum=0;
  for(let c=0;c<3;c++){
   const mean=votes[q+5+c]/s;
   varSum+=Math.max(0,votes[q+8+c]/s-mean*mean);
   votes[q+5+c]=mean-rgba[targets[z]*4+c]
  }
  votes[q+2]*=.96*Math.min(1,(s-votes[q+1])/.30)/(1+varSum/675);
  coverage+=votes[q+2]
 }
 coverage/=count;
 if(coverage<=.15)return;
 let meaningful=0;
 for(let z=0;z<count;z++){
  const q=z*11;
  if(!votes[q+2])continue;
  const peak=Math.max(Math.abs(votes[q+5]),Math.abs(votes[q+6]),Math.abs(votes[q+7]));
  if(coverage<.6){
   const alignment=Math.hypot(votes[q+3],votes[q+4])/votes[q];
   const risk=Math.max(0,Math.min(1,(alignment-.80)/.15))*Math.max(0,Math.min(1,(peak-20)/20));
   votes[q+2]*=Math.min(1,(coverage-.15)/.15)*(1-Math.min(1,(.60-coverage)/.3)*risk)
  }
  if(peak*votes[q+2]>=12)meaningful++
 }
 if(meaningful<8)return;
 for(let z=0;z<count;z++){
  const q=z*11;
  if(!votes[q+2])continue;
  for(let c=0;c<3;c++)rgba[4*targets[z]+c]+=votes[q+2]*votes[q+5+c]
 }
}

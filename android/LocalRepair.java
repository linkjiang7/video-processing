package cn.yingxia.offline;

import android.content.res.AssetFileDescriptor;
import android.content.res.AssetManager;
import android.util.Base64;
import android.webkit.JavascriptInterface;
import java.io.FileInputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.FloatBuffer;
import java.nio.channels.FileChannel;
import java.security.MessageDigest;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ScheduledThreadPoolExecutor;
import java.util.concurrent.ScheduledFuture;
import java.util.concurrent.TimeUnit;
import ai.onnxruntime.OnnxTensor;
import ai.onnxruntime.OrtEnvironment;
import ai.onnxruntime.OrtLoggingLevel;
import ai.onnxruntime.OrtSession;

/** Only accepts a fixed-size RGB crop and its binary mask. No file paths,
 * URLs, names, JavaScript or arbitrary dimensions cross this interface. */
public final class LocalRepair {
    public interface Sink { void complete(int id, String result); }
    private static final int SIZE=192, AREA=SIZE*SIZE;
    private static final String HASH="d0608e2f13272a84a83790f7ce6fb94e251fc750411a106e2a927631dc5c6abc";
    private final AssetManager assets;
    private final Sink sink;
    private final ScheduledThreadPoolExecutor executor=new ScheduledThreadPoolExecutor(1);
    private OrtEnvironment environment;
    private OrtSession session;
    private ScheduledFuture<?> release;
    private int current;
    private boolean destroyed;
    private OrtSession.RunOptions running;

    LocalRepair(AssetManager a, Sink s) {
        assets=a;
        sink=s;
        executor.setRemoveOnCancelPolicy(true);
    }

    private void load() throws Exception {
        if(session!=null)return;
        // This asset is uncompressed in the APK. Map it read-only, without
        // allocating a model-size Java byte[] or writing media to storage.
        try(AssetFileDescriptor fd=assets.openFd("LaMa-192.onnx");
            FileInputStream stream=fd.createInputStream()) {
            if(fd.getLength()!=87902717)throw new IOException("Invalid model size");
            ByteBuffer data=stream.getChannel().map(FileChannel.MapMode.READ_ONLY,fd.getStartOffset(),fd.getLength());
            MessageDigest hash=MessageDigest.getInstance("SHA-256");
            hash.update(data.duplicate());
            byte[] bytes=hash.digest();
            for(int i=0;i<bytes.length;i++){
                if((bytes[i]&255)!=Integer.parseInt(HASH.substring(2*i,2*i+2),16))
                    throw new IOException("Invalid model");
            }
            environment=OrtEnvironment.getEnvironment();
            environment.setTelemetry(false);
            try(OrtSession.SessionOptions opt=new OrtSession.SessionOptions()){
                opt.setIntraOpNumThreads(Math.min(4,Math.max(1,Runtime.getRuntime().availableProcessors()/2)));
                opt.setInterOpNumThreads(1);
                opt.setMemoryPatternOptimization(false);
                opt.setSessionLogLevel(OrtLoggingLevel.ORT_LOGGING_LEVEL_ERROR);
                opt.addConfigEntry("session.intra_op.allow_spinning","0");
                session=environment.createSession(data,opt);
            }
        }
    }

    private void releaseModel(){
        if(session!=null)try{session.close();}catch(Exception ignored){}
        session=null;
    }

    private static FloatBuffer floats(int count){
        return ByteBuffer.allocateDirect(count*4).order(ByteOrder.nativeOrder()).asFloatBuffer();
    }

    private synchronized boolean active(int id){return !destroyed&&current==id;}

    private String predict(int id,String packed) throws Exception {
        if(!active(id))return "";
        byte[] data=Base64.decode(packed,Base64.NO_WRAP);
        if(data.length!=4*AREA)return "";
        load();
        if(!active(id))return "";
        FloatBuffer rgb=floats(3*AREA), mask=floats(AREA);
        for(int i=0;i<AREA;i++){
            boolean hole=data[4*i+3]!=0;
            mask.put(i,hole?1f:0f);
            for(int c=0;c<3;c++)rgb.put(c*AREA+i,hole?0f:(data[4*i+c]&255)/255f);
        }
        try(OnnxTensor image=OnnxTensor.createTensor(environment,rgb,new long[]{1,3,SIZE,SIZE});
            OnnxTensor holes=OnnxTensor.createTensor(environment,mask,new long[]{1,1,SIZE,SIZE});
            OrtSession.RunOptions options=new OrtSession.RunOptions()){
            Map<String,OnnxTensor> inputs=new HashMap<>();
            inputs.put("image",image);
            inputs.put("mask",holes);
            synchronized(this){if(!active(id))return "";running=options;}
            try(OrtSession.Result result=session.run(inputs,options)){
                FloatBuffer pixels=((OnnxTensor)result.get(0)).getFloatBuffer();
                if(pixels.remaining()!=3*AREA)return "";
                byte[] out=new byte[3*AREA];
                for(int i=0;i<AREA;i++)for(int c=0;c<3;c++){
                    float value=pixels.get(c*AREA+i);
                    if(!Float.isFinite(value))return "";
                    out[3*i+c]=(byte)Math.round(Math.max(0f,Math.min(255f,value)));
                }
                return Base64.encodeToString(out,Base64.NO_WRAP);
            }finally{synchronized(this){running=null;}}
        }
    }

    @JavascriptInterface public synchronized boolean run(int id,String packed){
        if(destroyed||current!=0||id<=0||packed==null||packed.length()!=4*AREA/3*4)return false;
        if(release!=null)release.cancel(false);
        current=id;
        executor.execute(()->{
            String answer="";
            try{answer=predict(id,packed);}
            catch(Exception|LinkageError|OutOfMemoryError problem){releaseModel();}
            synchronized(this){
                if(!destroyed&&current==id){
                    current=0;
                    sink.complete(id,answer);
                }
                if(!destroyed&&current==0){
                    if(release!=null)release.cancel(false);
                    release=executor.schedule(this::releaseModel,45,TimeUnit.SECONDS);
                }
            }
        });
        return true;
    }

    @JavascriptInterface public synchronized void cancel(int id){
        if(current!=id)return;
        current=0;
        if(running!=null)try{running.setTerminate(true);}catch(Exception ignored){}
    }

    synchronized void close(){
        if(destroyed)return;
        destroyed=true;
        if(current!=0)cancel(current);
        if(release!=null)release.cancel(false);
        executor.execute(this::releaseModel);
        executor.shutdown();
    }
}

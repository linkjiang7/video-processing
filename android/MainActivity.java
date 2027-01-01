package cn.yingxia.offline;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.ClipData;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.Insets;
import android.graphics.drawable.ColorDrawable;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.View;
import android.view.WindowInsets;
import android.view.WindowManager;
import android.webkit.JavascriptInterface;
import android.webkit.RenderProcessGoneDetail;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;
import android.widget.TextView;
import android.widget.Toast;
import android.util.Base64;
import java.io.BufferedOutputStream;
import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.Locale;

/** A local WebView with a single packaged page. No network or storage permissions. */
public final class MainActivity extends Activity {
    private static final String SITE="https://appassets.androidplatform.net/";
    private static final int SELECT=40, SAVE=41;
    private final Handler ui=new Handler(Looper.getMainLooper());
    private WebView web;
    private FrameLayout root;
    private TextView loading;
    private ValueCallback<Uri[]> pickCallback;
    private final SaveTarget target=new SaveTarget();
    private boolean destroyed,crashed;
    private LocalRepair engine;

    @SuppressLint("SetJavaScriptEnabled")
    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        final int bg=Color.rgb(246,248,252);
        getWindow().setBackgroundDrawable(new ColorDrawable(bg));
        getWindow().setStatusBarColor(bg);getWindow().setNavigationBarColor(bg);
        getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR |
            (Build.VERSION.SDK_INT>=27?View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR:0));
        root=new FrameLayout(this);root.setBackgroundColor(bg);
        if(Build.VERSION.SDK_INT>=35)root.setOnApplyWindowInsetsListener((view,wi)->{
            Insets in=wi.getInsets(WindowInsets.Type.systemBars()|WindowInsets.Type.displayCutout()|WindowInsets.Type.ime());
            view.setPadding(in.left,in.top,in.right,in.bottom);return wi;
        });
        setContentView(root);
        web=new WebView(this);
        root.addView(web,new FrameLayout.LayoutParams(-1,-1));
        loading=new TextView(this);
        loading.setGravity(Gravity.CENTER);loading.setBackgroundColor(bg);loading.setTextColor(Color.rgb(65,93,242));
        loading.setText("映匣  ·  正在准备离线工具…");loading.setTextSize(16);
        root.addView(loading,new FrameLayout.LayoutParams(-1,-1));
        web.setBackgroundColor(bg);
        WebSettings settings=web.getSettings();
        settings.setJavaScriptEnabled(true);settings.setAllowFileAccess(false);settings.setAllowContentAccess(false);
        settings.setBlockNetworkLoads(true);settings.setDomStorageEnabled(false);
        settings.setCacheMode(WebSettings.LOAD_NO_CACHE);settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        settings.setSupportMultipleWindows(false);settings.setJavaScriptCanOpenWindowsAutomatically(false);
        WebView.setWebContentsDebuggingEnabled(false);
        web.addJavascriptInterface(target,"YingXiaSave");
        engine=new LocalRepair(getAssets(),(id,data)->ui.post(()->{
            // The response is a numeric token plus Base64 from our encoder.
            if(!destroyed&&!crashed)web.evaluateJavascript(
                "window.yxNativeResult&&window.yxNativeResult("+id+",'"+data+"')",null);
        }));
        web.addJavascriptInterface(engine,"YingXiaAI");
        web.setWebViewClient(new WebViewClient(){
            @Override public WebResourceResponse shouldInterceptRequest(WebView view,WebResourceRequest req){
                String url=req.getUrl().toString();
                if((SITE+"index.html").equals(url)&&"GET".equals(req.getMethod())){
                    try{return new WebResourceResponse("text/html","utf-8",getAssets().open("index.html"));}
                    catch(IOException e){ui.post(()->loading.setText("离线文件缺失，请重新安装映匣。"));}
                }
                return new WebResourceResponse("text/plain","utf-8",404,"Not Found",null,new ByteArrayInputStream(new byte[0]));
            }
            @Override public boolean shouldOverrideUrlLoading(WebView view,WebResourceRequest req){return true;}
            @Override public void onPageFinished(WebView view,String url){
                if(!url.equals(SITE+"index.html"))return;
                view.evaluateJavascript("!!window.YXLocal",ok->{
                    if("true".equals(ok))loading.setVisibility(View.GONE);
                    else loading.setText("当前系统浏览器无法启动离线工具。\n请更新 Android System WebView 后重试。");
                });
            }
            @Override public boolean onRenderProcessGone(WebView view, RenderProcessGoneDetail detail){
                crashed=true;engine.close();target.abort();root.removeView(view);view.destroy();
                loading.setText("系统释放了处理进程，任务未保存。\n点击重新打开，建议换用较短的片段。");
                loading.setOnClickListener(v->recreate());loading.setVisibility(View.VISIBLE);return true;
            }
        });
        web.setWebChromeClient(new WebChromeClient(){
            @Override public boolean onShowFileChooser(WebView v,ValueCallback<Uri[]> callback,FileChooserParams params){
                if(pickCallback!=null)pickCallback.onReceiveValue(null);
                pickCallback=callback;
                Intent chooser=new Intent(Intent.ACTION_OPEN_DOCUMENT);
                chooser.addCategory(Intent.CATEGORY_OPENABLE);
                chooser.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                chooser.putExtra(Intent.EXTRA_ALLOW_MULTIPLE,params.getMode()==FileChooserParams.MODE_OPEN_MULTIPLE);
                String accept="*/*";
                for(String s:params.getAcceptTypes())if(s!=null){
                    if(s.contains("image/*"))accept="image/*";
                    if(s.contains("video/*"))accept="video/*";
                    if(s.contains("audio/*"))accept="audio/*";
                }
                chooser.setType(accept);
                try{startActivityForResult(chooser,SELECT);}
                catch(Exception e){callback.onReceiveValue(null);pickCallback=null;toast("无法打开系统文件选择器");}
                return true;
            }
        });
        web.loadUrl(SITE+"index.html");
    }
    private void toast(String message){Toast.makeText(this,message,Toast.LENGTH_LONG).show();}
    private void notifyTarget(boolean ok){
        if(!destroyed&&!crashed)web.evaluateJavascript("if(window.yxDestination)window.yxDestination("+ok+")",null);
    }
    private static boolean readable(Uri uri){
        return uri!=null&&"content".equals(uri.getScheme())&&uri.getAuthority()!=null;
    }
    @Override protected void onActivityResult(int req,int code,Intent data){
        super.onActivityResult(req,code,data);
        if(req==SELECT){
            if(pickCallback==null)return;
            ArrayList<Uri> list=new ArrayList<>();
            if(code==RESULT_OK&&data!=null){
                ClipData clip=data.getClipData();
                if(clip!=null)for(int i=0;i<clip.getItemCount()&&i<=100;i++){
                    Uri uri=clip.getItemAt(i).getUri();if(readable(uri)&&!list.contains(uri))list.add(uri);
                }
                else if(readable(data.getData()))list.add(data.getData());
            }
            pickCallback.onReceiveValue(list.isEmpty()?null:list.toArray(new Uri[0]));
            pickCallback=null;
        }else if(req==SAVE){
            Uri destination=code==RESULT_OK&&data!=null?data.getData():null;
            if(!readable(destination)){target.abort();notifyTarget(false);return;}
            new Thread(()->{
                boolean ok=target.open(destination);
                ui.post(()->notifyTarget(ok));
            },"yx-output").start();
        }
    }
    /** Bytes may only be written into a new document selected in the system picker. */
    public final class SaveTarget {
        private OutputStream stream;
        private boolean pending;
        private long expected,count;
        @JavascriptInterface public synchronized void begin(String name,String mime,long size){
            if(pending||size<1||name==null||mime==null||name.length()>200||!mime.matches("(image|audio|video|application)/[A-Za-z0-9.+-]+")){
                ui.post(()->notifyTarget(false));return;
            }
            if(!name.toLowerCase(Locale.ROOT).matches("[^/\\\\]+\\.(zip|mp4|mov|gif|mp3|wav|m4a|flac|aac|ogg|opus|jpg|jpeg|png|webp|bmp|tiff)")){
                ui.post(()->notifyTarget(false));return;
            }
            pending=true;expected=size;count=0;
            ui.post(()->{
                Intent create=new Intent(Intent.ACTION_CREATE_DOCUMENT);
                create.addCategory(Intent.CATEGORY_OPENABLE);
                create.setType(mime);
                create.putExtra(Intent.EXTRA_TITLE,name);
                try{startActivityForResult(create,SAVE);}
                catch(Exception e){abort();notifyTarget(false);toast("无法选择保存位置");}
            });
        }
        synchronized boolean open(Uri dest){
            if(!pending||stream!=null||destroyed)return false;
            try{
                OutputStream raw=getContentResolver().openOutputStream(dest,"w");
                if(raw==null)throw new IOException();
                stream=new BufferedOutputStream(raw,262144);
                return true;
            }catch(Exception e){abort();return false;}
        }
        @JavascriptInterface public synchronized boolean write(String chunk){
            if(stream==null||chunk==null||chunk.length()>400000)return false;
            try{
                byte[] buf=Base64.decode(chunk,Base64.NO_WRAP);
                if(count+buf.length>expected)return false;
                stream.write(buf);count+=buf.length;return true;
            }catch(Exception e){abort();return false;}
        }
        @JavascriptInterface public synchronized boolean finish(){
            try{
                if(stream==null||count!=expected)return false;
                stream.flush();stream.close();stream=null;return true;
            }catch(Exception e){return false;}
            finally{abort();}
        }
        @JavascriptInterface public synchronized void abort(){
            if(stream!=null)try{stream.close();}catch(Exception ignored){}
            stream=null;pending=false;count=expected=0;
        }
    }
    @Override public void onBackPressed(){
        if(crashed||loading.getVisibility()==View.VISIBLE){finish();return;}
        web.evaluateJavascript("window.yxBack?window.yxBack():0",code->{
            if("1".equals(code))return;
            if("0".equals(code)){finish();return;}
            String note="3".equals(code)?"退出将中止正在进行的任务。":"请确认需要的结果已保存。退出后将清空本次任务。";
            new AlertDialog.Builder(this).setTitle("退出映匣？").setMessage(note)
                .setPositiveButton("退出",(d,i)->finish()).setNegativeButton("继续使用",null).show();
        });
    }
    @Override protected void onDestroy(){
        destroyed=true;
        if(engine!=null)engine.close();
        target.abort();
        if(pickCallback!=null)pickCallback.onReceiveValue(null);
        if(!crashed&&web!=null){web.removeJavascriptInterface("YingXiaAI");web.removeJavascriptInterface("YingXiaSave");root.removeView(web);web.destroy();}
        super.onDestroy();
    }
}

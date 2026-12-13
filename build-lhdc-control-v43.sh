#!/usr/bin/env bash
set -euo pipefail
# Builds a local test APK. Does not install it or modify the phone.
output="${1:-$PWD/LHDC-Control-v43.apk}"
output=$(realpath -m "$output")
for cmd in javac jar keytool zip; do command -v "$cmd" >/dev/null || { echo "Missing $cmd (JDK and zip required)" >&2; exit 1; }; done
sdk="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-/opt/android-sdk}}"
if [[ ! -d "$sdk/platforms" && -d "$HOME/Android/Sdk/platforms" ]]; then sdk="$HOME/Android/Sdk"; fi
bt=$(find "$sdk/build-tools" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort -V | tail -1 || true)
platform=$(find "$sdk/platforms" -name android.jar -type f 2>/dev/null | sort -V | tail -1 || true)
if [[ -z "$bt" || -z "$platform" ]]; then echo "Need Android SDK Build-Tools and one SDK Platform under $sdk (NDK alone is insufficient)." >&2; exit 1; fi
for cmd in aapt2 d8 zipalign apksigner; do [[ -x "$bt/$cmd" ]] || { echo "Missing $bt/$cmd" >&2; exit 1; }; done
# Default to the original desktop key; override to match the installed Termux build.
key=$(realpath -m "${LHDC_SIGNING_KEY:-$HOME/.local/share/lhdc-quality-test/test.jks}")
[[ -f "$key" ]] || { echo "Signing key missing: $key" >&2; exit 1; }
keytool -list -keystore "$key" -storepass android -alias lhdctest >/dev/null
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
mkdir -p stub/de/robv/android/xposed/callbacks src/org/lhdc/qualitytest assets stubclasses classes dex
# Compile-only API signatures. The real implementations are supplied by LSPosed.
cat > stub/de/robv/android/xposed/IXposedHookLoadPackage.java <<'JAVA'
package de.robv.android.xposed;
import de.robv.android.xposed.callbacks.XC_LoadPackage;
public interface IXposedHookLoadPackage { void handleLoadPackage(XC_LoadPackage.LoadPackageParam p) throws Throwable; }
JAVA
cat > stub/de/robv/android/xposed/callbacks/XC_LoadPackage.java <<'JAVA'
package de.robv.android.xposed.callbacks;
public class XC_LoadPackage { public static class LoadPackageParam { public String packageName, processName; public ClassLoader classLoader; } }
JAVA
cat > stub/de/robv/android/xposed/XC_MethodHook.java <<'JAVA'
package de.robv.android.xposed;
public abstract class XC_MethodHook {
  protected void beforeHookedMethod(MethodHookParam p) throws Throwable {}
  protected void afterHookedMethod(MethodHookParam p) throws Throwable {}
  public class Unhook {}
  public static class MethodHookParam { public Object thisObject; public Object[] args; public Object getResult(){return null;} public void setResult(Object o){} public boolean hasThrowable(){return false;} }
}
JAVA
cat > stub/de/robv/android/xposed/XposedBridge.java <<'JAVA'
package de.robv.android.xposed;
import java.lang.reflect.Member;
public class XposedBridge { public static XC_MethodHook.Unhook hookMethod(Member m, XC_MethodHook h){return null;} public static void log(String s){} }
JAVA
cat > src/org/lhdc/qualitytest/Hook.java <<'JAVA'
package org.lhdc.qualitytest;
import de.robv.android.xposed.*;
import de.robv.android.xposed.callbacks.XC_LoadPackage;
import java.lang.reflect.Method;
import java.lang.reflect.Member;
import android.util.Log;

public final class Hook implements IXposedHookLoadPackage {
    private static final String TAG = "LHDCQualityTest";
    private static final int LHDC = 7; // Verified for the supplied Android 17 framework.
    private static final ThreadLocal<Integer> DEPTH = new ThreadLocal<>();
    private static final ThreadLocal<Integer> EVENT_DEPTH = new ThreadLocal<>();
    private static void log(String s) { Log.i(TAG,s); XposedBridge.log(TAG+": "+s); }
    private static int type(Method m,Object o) throws Exception { return ((Number)m.invoke(o)).intValue(); }
    private static long quality(Method m,Object o) throws Exception { return ((Number)m.invoke(o)).longValue(); }
    @Override public void handleLoadPackage(XC_LoadPackage.LoadPackageParam p) {
        if (!"com.android.bluetooth".equals(p.packageName) || !"com.android.bluetooth".equals(p.processName)) return;
        try {
            Class<?> c = Class.forName("android.bluetooth.BluetoothCodecConfig", false,p.classLoader);
            Class<?> status = Class.forName("android.bluetooth.BluetoothCodecStatus",false,p.classLoader);
            Class<?> device = Class.forName("android.bluetooth.BluetoothDevice",false,p.classLoader);
            Class<?> owner = Class.forName("com.android.bluetooth.a2dp.A2dpCodecConfig",false,p.classLoader);
            final Method type = c.getMethod("getCodecType");
            final Method q = c.getMethod("getCodecSpecific1");
            final Method current = status.getMethod("getCodecConfig");
            Method compare = c.getMethod("sameCodecSpecificParameters",c);
            Method setter = owner.getDeclaredMethod("setCodecConfigPreference",device,status,c);
            // Restrict correction to the known request path in the Bluetooth process.
            XposedBridge.hookMethod(compare,new XC_MethodHook(){
                @Override protected void afterHookedMethod(MethodHookParam h) {
                    try {
                        Integer depth = DEPTH.get();
                        if (depth == null || depth == 0 || h.hasThrowable() || !Boolean.TRUE.equals(h.getResult())) return;
                        Object a=h.thisObject,b=h.args[0];
                        if (a==null || b==null || type(type,a)!=LHDC || type(type,b)!=LHDC) return;
                        long x=quality(q,a),y=quality(q,b);
                        // Zero is the app's preliminary unspecified-quality request.
                        // Preserve the original equality result for zero and for the same index.
                        // Other config differences are still checked by Android normally.
                        if (x == 0 || y == 0) {
                            log("leave unspecified quality comparison unchanged");
                            return;
                        }
                        if ((x & 0x8000L) == 0 || (y & 0x8000L) == 0) return;
                        if ((x & 0xffL) != (y & 0xffL)) {
                            h.setResult(false);
                            log("forward quality change: 0x"+Long.toHexString(x)+" -> 0x"+Long.toHexString(y));
                        } else {
                            log("same LHDC quality index; leave comparison unchanged");
                        }
                    } catch(Throwable e){log("comparison error: "+e);}
                }
            });
            XposedBridge.hookMethod(setter,new XC_MethodHook(){
                @Override protected void beforeHookedMethod(MethodHookParam h){
                    Integer n=DEPTH.get();DEPTH.set(n==null?1:n+1);
                    try {
                        Object wanted=h.args[2];
                        if(wanted==null || type(type,wanted)!=LHDC) return;
                        Object old=h.args[1]==null?null:current.invoke(h.args[1]);
                        log("request type=7 quality=0x"+Long.toHexString(quality(q,wanted))+" current="+(old==null?"none":("type="+type(type,old)+" quality=0x"+Long.toHexString(quality(q,old)))));
                    }catch(Throwable e){log("request log error: "+e);}
                }
                @Override protected void afterHookedMethod(MethodHookParam h){Integer n=DEPTH.get();if(n==null || n<=1)DEPTH.remove();else DEPTH.set(n-1);}
            });
            // Optional ART deoptimization prevents an already-inlined comparison from hiding the hook.
            try { XposedBridge.class.getMethod("deoptimizeMethod",Member.class).invoke(null,setter); }
            catch(Throwable ignored){log("optional caller deoptimization unavailable");}
            // The state machine normally treats equal PCM parameters as no need
            // to reopen audio, even when native code has ended the HAL session.
            Class<?> sm = Class.forName("com.android.bluetooth.a2dp.A2dpStateMachine",false,p.classLoader);
            Method event = sm.getDeclaredMethod("processCodecConfigEvent",status);
            Method feeding = c.getMethod("sameAudioFeedingParameters",c);
            XposedBridge.hookMethod(event,new XC_MethodHook(){
                @Override protected void beforeHookedMethod(MethodHookParam h){
                    Integer n=EVENT_DEPTH.get(); EVENT_DEPTH.set(n==null?1:n+1);
                }
                @Override protected void afterHookedMethod(MethodHookParam h){
                    Integer n=EVENT_DEPTH.get(); if(n==null || n<=1) EVENT_DEPTH.remove(); else EVENT_DEPTH.set(n-1);
                }
            });
            XposedBridge.hookMethod(feeding,new XC_MethodHook(){
                @Override protected void afterHookedMethod(MethodHookParam h){
                    try {
                        Integer n=EVENT_DEPTH.get();
                        if(n==null || n==0 || h.hasThrowable() || !Boolean.TRUE.equals(h.getResult())) return;
                        Object a=h.thisObject,b=h.args[0];
                        if(a==null || b==null || type(type,a)!=LHDC || type(type,b)!=LHDC) return;
                        long x=quality(q,a), y=quality(q,b);
                        if((x & 0x8000L)==0 || (y & 0x8000L)==0 || (x & 0xffL)==(y & 0xffL)) return;
                        h.setResult(false);
                        log("force audio config notification for LHDC quality change: 0x"+Long.toHexString(x)+" -> 0x"+Long.toHexString(y));
                    }catch(Throwable e){log("audio config comparison error: "+e);}
                }
            });
            try { XposedBridge.class.getMethod("deoptimizeMethod",Member.class).invoke(null,event); }
            catch(Throwable ignored){log("optional event deoptimization unavailable");}
            log("v3 hook installed (Bluetooth process only)");
            try { ControlBridge.install(p.classLoader); }
            catch(Throwable e){log("control bridge installation failed: "+e);}
        } catch(Throwable e){log("hook not fully installed: "+e);}
    }
}
JAVA
cat > src/org/lhdc/qualitytest/ControlBridge.java <<'LHDC_CONTROL_JAVA'
package org.lhdc.qualitytest;

import android.app.Application;
import android.os.Handler;
import android.os.Looper;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.Build;
import android.util.Log;
import de.robv.android.xposed.XC_MethodHook;
import de.robv.android.xposed.XposedBridge;
import java.lang.reflect.Method;
import java.lang.reflect.Constructor;

/** Runs only inside the Bluetooth process, alongside the original v3 hooks. */
public final class ControlBridge {
    static final String ACTION = "org.lhdc.qualitytest.CONTROL_V4";
    private static boolean registered;
    private ControlBridge() {}

    private static void report(String msg) {
        Log.i("LHDCControl", msg);
        XposedBridge.log("LHDCControl: " + msg);
    }

    public static void install(final ClassLoader loader) throws Exception {
        report("v4.3 bridge initialization scheduled");
        // LSPosed may invoke handleLoadPackage during Application.attach itself.
        // Resolve the initialized application on the main thread after startup.
        Handler main = new Handler(Looper.getMainLooper());
        main.post(new Runnable() {
            private int attempts;
            @Override public void run() {
                if (registered) return;
                try {
                    Class<?> at = Class.forName("android.app.ActivityThread");
                    Method get = at.getDeclaredMethod("currentApplication");
                    get.setAccessible(true);
                    Application app = (Application)get.invoke(null);
                    if (app != null && "com.android.bluetooth".equals(app.getPackageName())) {
                        register(app, loader);
                        return;
                    }
                    if (++attempts >= 40) {
                        report("Bridge registration failed: Bluetooth application unavailable");
                        return;
                    }
                    main.postDelayed(this, 250);
                } catch (Throwable e) {
                    report("Bridge registration failed: " + Log.getStackTraceString(e));
                }
            }
        });
    }

    private static void register(Context ctx, final ClassLoader loader) {
        BroadcastReceiver receiver = new BroadcastReceiver() {
            @Override public void onReceive(Context c, Intent i) {
                if (!ACTION.equals(i.getAction()) || !isOrderedBroadcast()) return;
                try {
                    setResultData(handle(loader, i.getIntExtra("index", -1)));
                    setResultCode(1);
                } catch (Throwable e) {
                    report("Control request failed: " + Log.getStackTraceString(e));
                    Throwable cause = e instanceof java.lang.reflect.InvocationTargetException && e.getCause()!=null ? e.getCause() : e;
                    setResultData("LHDCCTL|ERROR|" + cause.getClass().getSimpleName() + ": " + String.valueOf(cause.getMessage()).replace('|','/').replace('"','\'').replace('\n',' ').replace('\r',' '));
                    setResultCode(2);
                }
            }
        };
        IntentFilter filter = new IntentFilter(ACTION);
        if (Build.VERSION.SDK_INT >= 33)
            ctx.registerReceiver(receiver, filter, "android.permission.DUMP", null, Context.RECEIVER_EXPORTED);
        else ctx.registerReceiver(receiver, filter, "android.permission.DUMP", null);
        registered = true;
        report("Control bridge registered (v4.3)");
    }

    private static Object call(Object obj, String name) throws Exception {
        return ServiceLookup.method(obj.getClass(),name).invoke(obj);
    }
    private static int number(Object obj, String name) throws Exception {
        return ((Number)call(obj, name)).intValue();
    }
    private static String handle(ClassLoader loader, int index) throws Exception {
        if (index < -1 || index > 9) return "LHDCCTL|ERROR|InvalidIndex";
        Class<?> svc = Class.forName("com.android.bluetooth.a2dp.A2dpService", false, loader);
        Class<?> dev = Class.forName("android.bluetooth.BluetoothDevice", false, loader);
        Class<?> cfg = Class.forName("android.bluetooth.BluetoothCodecConfig", false, loader);
        Object service = ServiceLookup.a2dp(loader, svc);
        if (service == null) return "LHDCCTL|OFF";
        Object device = ServiceLookup.method(svc,"getActiveDevice").invoke(service);
        if (device == null) return "LHDCCTL|OFF";
        Object status = ServiceLookup.method(svc,"getCodecStatus", dev).invoke(service, device);
        Object current = status == null ? null : call(status, "getCodecConfig");
        if (current == null || number(current,"getCodecType") != 7) return "LHDCCTL|OFF";
        long quality = ((Number)call(current,"getCodecSpecific1")).longValue();
        Method isPlaying = ServiceLookup.method(svc,"isA2dpPlaying", dev);
        isPlaying.setAccessible(true);
        boolean playing = Boolean.TRUE.equals(isPlaying.invoke(service, device));
        int rate = number(current,"getSampleRate"), bits = number(current,"getBitsPerSample");
        if (index >= 0) {
            // Request only LHDC quality, keep the current PCM configuration. Never switch codecs.
            // Reuse the exact negotiated codec type on newer Android instead of
            // reconstructing a potentially different vendor codec from its integer ID.
            Constructor<?> ctor;
            Object codecType;
            try {
                Method extended=ServiceLookup.method(cfg,"getExtendedCodecType");
                codecType=extended.invoke(current);
                if(codecType==null) throw new IllegalStateException("Missing negotiated codec type");
                ctor=cfg.getDeclaredConstructor(extended.getReturnType(),int.class,int.class,int.class,int.class,
                    long.class,long.class,long.class,long.class);
            } catch(NoSuchMethodException legacy) {
                codecType=7;
                ctor=cfg.getDeclaredConstructor(int.class,int.class,int.class,int.class,int.class,
                    long.class,long.class,long.class,long.class);
            }
            ctor.setAccessible(true);
            // Same quality-only request representation used by Codecobo in the verified logs.
            Object wanted=ctor.newInstance(codecType,1000000,rate,bits,
                    number(current,"getChannelMode"),0x8000L|index,0L,0L,0L);
            if(number(wanted,"getCodecType")!=7) throw new IllegalStateException("Constructed codec is not LHDC");
            if (!device.equals(ServiceLookup.method(svc,"getActiveDevice").invoke(service))) return "LHDCCTL|OFF";
            Object latest = ServiceLookup.method(svc,"getCodecStatus", dev).invoke(service, device);
            if (latest == null) return "LHDCCTL|OFF";
            Object latestCfg = call(latest,"getCodecConfig");
            if (latestCfg == null || number(latestCfg,"getCodecType") != 7) return "LHDCCTL|OFF";
            if (number(latestCfg,"getSampleRate") != rate || number(latestCfg,"getBitsPerSample") != bits || number(latestCfg,"getChannelMode") != number(current,"getChannelMode")) return "LHDCCTL|ERROR|AudioFormatChanged";
            if(!Boolean.TRUE.equals(ServiceLookup.method(latest.getClass(),"isCodecConfigSelectable",cfg).invoke(latest,wanted)))
                return "LHDCCTL|ERROR|Android rejected codec configuration as not selectable";
            report("Requesting quality=0x"+Long.toHexString(0x8000L|index)+" from 0x"+Long.toHexString(quality));
            ServiceLookup.method(svc,"setCodecConfigPreference",dev,cfg).invoke(service,device,wanted);
            report("Setter returned; awaiting native encoder confirmation (not proof of success)");
            return "LHDCCTL|SENT";
        }
        return "LHDCCTL|ON|" + android.os.Process.myPid() + "|" + (playing?1:0) + "|"
                + Long.toHexString(quality) + "|" + rate + "|" + bits + "|" + device.hashCode();
    }
}
LHDC_CONTROL_JAVA
cat > src/org/lhdc/qualitytest/ServiceLookup.java <<'LHDC_CONTROL_JAVA'
package org.lhdc.qualitytest;
import java.lang.reflect.Method;
import java.lang.reflect.Field;
import java.lang.reflect.Modifier;
import java.util.Optional;

/** Resolve the currently started profile on each request; do not retain stale service objects. */
final class ServiceLookup {
    static Method method(Class<?> c,String name,Class<?>... args) throws NoSuchMethodException {
        for(Class<?> k=c;k!=null;k=k.getSuperclass()) {
            try { Method m=k.getDeclaredMethod(name,args);m.setAccessible(true);return m; }
            catch(NoSuchMethodException ignored) {}
        }
        Method m=c.getMethod(name,args);m.setAccessible(true);return m;
    }
    static Object a2dp(ClassLoader loader, Class<?> svc) throws Exception {
        Method legacy=null;
        try { legacy=method(svc,"getA2dpService"); } catch(NoSuchMethodException ignored) {}
        if(legacy!=null && Modifier.isStatic(legacy.getModifiers())) return checked(svc,legacy.invoke(null));
        Class<?> adapter=Class.forName("com.android.bluetooth.btservice.AdapterService",false,loader);
        Object instance=adapterInstance(adapter);
        if(instance==null) return null;
        Method getter=null;
        try { getter=method(adapter,"getA2dpService"); } catch(NoSuchMethodException ignored) {}
        if(getter!=null) return checked(svc,getter.invoke(instance));
        // A2DP is profile ID 2. The typed started-profile accessor is used by newer AOSP.
        try { getter=method(adapter,"getStartedProfile",int.class,Class.class); }
        catch(NoSuchMethodException ignored) {}
        if(getter!=null) return checked(svc,getter.invoke(instance,2,svc));
        throw new NoSuchMethodException("AdapterService A2DP profile accessor");
    }
    private static Object adapterInstance(Class<?> adapter) throws Exception {
        for(String name:new String[]{"deprecatedGetAdapterService","getAdapterService","getService"}) {
            Method m;
            try { m=method(adapter,name); } catch(NoSuchMethodException ignored) {continue;}
            if(Modifier.isStatic(m.getModifiers()) && adapter.isAssignableFrom(m.getReturnType())) return m.invoke(null);
        }
        Field f=adapter.getDeclaredField("sAdapterService");
        if(!Modifier.isStatic(f.getModifiers()) || !adapter.isAssignableFrom(f.getType())) throw new NoSuchFieldException("AdapterService singleton");
        f.setAccessible(true);return f.get(null);
    }
    private static Object checked(Class<?> svc,Object value) {
        if(value instanceof Optional) value=((Optional<?>)value).orElse(null);
        if(value==null || svc.isInstance(value)) return value;
        throw new IllegalStateException("Unexpected A2DP profile type: "+value.getClass().getName());
    }
}
LHDC_CONTROL_JAVA
cat > src/org/lhdc/qualitytest/MainActivity.java <<'LHDC_CONTROL_JAVA'
package org.lhdc.qualitytest;
import android.app.Activity;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.content.res.Configuration;
import android.graphics.Typeface;
import android.view.ViewGroup;
import android.widget.*;
import java.io.*;
import java.util.concurrent.*;
import java.util.regex.*;

public final class MainActivity extends Activity {
    private final Handler ui=new Handler(Looper.getMainLooper());
    private final ExecutorService worker=Executors.newSingleThreadExecutor();
    private final RootSession root=new RootSession();
    private TextView connection,actual,detail,mode,format,feedback;
    private Spinner choices;
    private Button apply;
    private boolean foreground,active,polling,requesting;
    private long generation, requestTime, since;
    private int pending=-1, selected=-1;
    private String session="";
    private Telemetry.Sample sample;
    private final Runnable tick=()->refresh();
    @Override public void onCreate(Bundle saved){
        boolean dark=(getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK)==Configuration.UI_MODE_NIGHT_YES;
        setTheme(dark?android.R.style.Theme_Material_NoActionBar:android.R.style.Theme_Material_Light_NoActionBar);
        super.onCreate(saved);
        if(android.os.Build.VERSION.SDK_INT>=30)getWindow().setDecorFitsSystemWindows(true);
        LinearLayout l=new LinearLayout(this);l.setOrientation(LinearLayout.VERTICAL);
        int p=(int)(20*getResources().getDisplayMetrics().density);l.setPadding(p,p,p,p);
        l.setFocusableInTouchMode(true);l.setDescendantFocusability(ViewGroup.FOCUS_BEFORE_DESCENDANTS);
        TextView title=text(l,"LHDC Control",24);title.setTypeface(null,Typeface.BOLD);
        connection=text(l,"Checking Bluetooth…",16);
        actual=text(l,"— kbps",44);actual.setTypeface(null,Typeface.BOLD);
        detail=text(l,"Waiting for encoder report",14);
        mode=text(l,"Selected mode: —",18);format=text(l,"Audio format: —",16);
        choices=new Spinner(this);ArrayAdapter<String> a=new ArrayAdapter<>(this,android.R.layout.simple_spinner_item,Telemetry.LABELS);
        a.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item);choices.setAdapter(a);l.addView(choices);
        apply=new Button(this);apply.setText("Apply bitrate");l.addView(apply);apply.setOnClickListener(v->request());
        feedback=text(l,"",15);
        text(l,"1,000 kbps requires 96 kHz; at 44.1/48 kHz it is capped at 900.",13);
        ScrollView scroll=new ScrollView(this);scroll.setFillViewport(true);scroll.addView(l);setContentView(scroll);l.requestFocus();scroll.post(()->scroll.scrollTo(0,0));
        controls();
    }
    private TextView text(LinearLayout l,String s,int sp){TextView v=new TextView(this);v.setText(s);v.setTextSize(sp);int pad=(int)(4*getResources().getDisplayMetrics().density);v.setPadding(0,pad,0,pad);l.addView(v,new LinearLayout.LayoutParams(-1,-2));return v;}
    private void controls(){boolean yes=active&&!requesting&&pending<0;choices.setEnabled(yes);apply.setEnabled(yes);}
    @Override protected void onStart(){super.onStart();foreground=true;generation++;active=false;pending=-1;selected=-1;session="";since=0;sample=null;controls();refresh();}
    @Override protected void onStop(){foreground=false;generation++;ui.removeCallbacks(tick);worker.execute(()->root.close());super.onStop();}
    @Override protected void onDestroy(){worker.execute(()->root.shutdown());worker.shutdown();super.onDestroy();}
    private static String broadcast(int i){return "/system/bin/am broadcast --user 0 --receiver-foreground -a org.lhdc.qualitytest.CONTROL_V4 -p com.android.bluetooth --ei index "+i;}
    private void refresh(){
        if(!foreground||polling||requesting)return;polling=true;long g=generation;
        worker.execute(()->{String state=null,logs="",err=null;
            try{state=RootSession.result(root.run(broadcast(-1)));String[] f=state.split("\\|");
                if(f.length==8&&"ON".equals(f[1])&&"1".equals(f[3])){
                    int pid=Integer.parseInt(f[2]);if(pid<=0)throw new IOException("Invalid Bluetooth PID");
                    logs=root.run("/system/bin/logcat -b all -d --pid="+pid+" -v epoch bluetooth:I '*:S' | grep -E 'lhdcv5_encoder::lhdc_api|setCodecConfigPreferenceNative|SetActivePeer' | tail -n 400");
                }
            }catch(Exception e){err=e.toString();}
            final String s=state,t=logs,error=err;
            ui.post(()->{polling=false;if(foreground&&generation==g&&!requesting){render(s,t,error);schedule();}else if(foreground&&!requesting)refresh();});
        });
    }
    private void schedule(){ui.removeCallbacks(tick);if(foreground)ui.postDelayed(tick,1500);}
    private void render(String s,String logs,String err){
        if(err!=null||s==null){clear("Unavailable: "+err);return;}
        String[] f=s.split("\\|");if(f.length!=8||!"ON".equals(f[1])){clear(s.contains("ERROR")?s:"LHDCv5 is not active");return;}
        try{
            int pid=Integer.parseInt(f[2]),sel=Telemetry.selected(Long.parseLong(f[4],16)),rate=Integer.parseInt(f[5]),bits=Integer.parseInt(f[6]);boolean playing="1".equals(f[3]);
            String key=f[2]+"/"+f[5]+"/"+f[6]+"/"+f[7];
            if(!key.equals(session)){if(!session.isEmpty()){since=System.currentTimeMillis();sample=null;if(pending>=0){feedback.setText("Audio configuration changed; request not confirmed");pending=-1;}}session=key;}
            if(selected!=sel){selected=sel;if(pending<0&&sel>=0)choices.setSelection(sel);}
            connection.setText(playing?"LHDCv5 • Playing":"LHDCv5 • Idle");
            mode.setText("Selected mode: "+(sel>=0?Telemetry.LABELS[sel]:"Unknown (0x"+f[4]+")"));
            format.setText(Telemetry.sampleRate(rate)+" kHz / "+Telemetry.bitDepth(bits)+" bit");
            if(!playing){sample=null;actual.setText("— kbps");detail.setText("Playback idle");}
            else{
                Telemetry.Sample x=Telemetry.latest(logs,pid,since);
                if(x!=null&&(sample==null||x.time>=sample.time))sample=x;
                actual.setText(sample==null?"— kbps":sample.rate+" kbps");
                detail.setText(sample==null?"Waiting for native encoder report":"Last encoder-reported bitrate • "+Math.max(0,(System.currentTimeMillis()-sample.time)/1000)+" s ago");
            }
            if(pending>=0){
                if(sel==pending&&playing&&Telemetry.confirms(sample,pending,rate,requestTime)){
                    feedback.setText("Confirmed: "+Telemetry.LABELS[pending]+" → "+sample.rate+" kbps");pending=-1;
                }else if(System.currentTimeMillis()-requestTime>15000){feedback.setText("Not confirmed: "+Telemetry.LABELS[pending]+"; Bluetooth mode is "+(sel<0?"unknown":Telemetry.LABELS[sel])+". "+(sample==null?"No fresh encoder report.":"Encoder reported "+sample.rate+" kbps."));pending=-1;}
                else feedback.setText("Waiting for "+Telemetry.LABELS[pending]+" confirmation…");
            }
            active=true;controls();
        }catch(Exception e){clear("Cannot decode Bluetooth status: "+e);}
    }
    private void clear(String msg){active=false;controls();connection.setText(msg);actual.setText("— kbps");mode.setText("Selected mode: —");format.setText("Audio format: —");detail.setText("No current encoder report");if(!session.isEmpty())since=System.currentTimeMillis();session="";sample=null;if(pending>=0){feedback.setText("Request not confirmed: "+msg);pending=-1;}selected=-1;controls();}
    private void request(){
        if(!active||requesting||pending>=0)return;final int index=choices.getSelectedItemPosition();if(index<0||index>9)return;
        if(index==selected){feedback.setText("Already selected; encoder readout is independent.");return;}
        requesting=true;controls();ui.removeCallbacks(tick);feedback.setText("Sending "+Telemetry.LABELS[index]+"…");final long g=generation;
        worker.execute(()->{String msg;long start=System.currentTimeMillis();try{msg=RootSession.result(root.run(broadcast(index)));}catch(Exception e){msg="Error: "+e;}final String result=msg;
            ui.post(()->{requesting=false;if(!foreground)return;if(generation!=g){refresh();return;}if(result.equals("LHDCCTL|SENT")){pending=index;requestTime=start;since=start;sample=null;actual.setText("— kbps");feedback.setText("Waiting for native encoder confirmation…");}else feedback.setText("Not applied: "+result);controls();refresh();});
        });
    }
}
LHDC_CONTROL_JAVA
cat > src/org/lhdc/qualitytest/Telemetry.java <<'LHDC_CONTROL_JAVA'
package org.lhdc.qualitytest;
import java.util.regex.*;
import java.math.BigDecimal;
import java.util.HashMap;
final class Telemetry {
    static final int[] RATES={0,256,320,400,500,600,700,800,900,1000};
    static final String[] LABELS={"Adaptive","256 kbps","320 kbps","400 kbps","500 kbps","600 kbps","700 kbps","800 kbps","900 kbps","1000 kbps"};
    private static final Pattern LINE=Pattern.compile("^\\s*(\\d+\\.\\d+)\\s+(\\d+)\\s+(\\d+)\\s+[VDIWEF]\\s+bluetooth\\s*:\\s+(.*)$");
    private static final Pattern TARGET=Pattern.compile("set target bitrate succeed \\(index:\\s*(\\d+),\\s*bitrate:\\s*(\\d+)\\)");
    private static final Pattern INIT=Pattern.compile("Init Encoder:.*?\\bbitrate=(\\d+)");
    private static final Pattern QUALITY=Pattern.compile("set target quality succeed:\\s*quality_index:\\s*(\\d+)\\s+bitrate_inx:\\s*(\\d+)");
    static final class Sample {final long time;final int rate,index,quality;Sample(long t,int r,int i,int q){time=t;rate=r;index=i;quality=q;}}
    static Sample latest(String logs,int pid,long since){
        Sample latest=null;HashMap<Integer,Sample> pending=new HashMap<>();
        for(String line:logs.split("\\n")){
            Matcher l=LINE.matcher(line);if(!l.find()||Integer.parseInt(l.group(2))!=pid)continue;
            long t=new BigDecimal(l.group(1)).movePointRight(3).longValue();if(t<since)continue;
            int tid=Integer.parseInt(l.group(3));String msg=l.group(4);
            if(!msg.contains("lhdcv5_encoder::lhdc_api"))continue;
            Matcher m=TARGET.matcher(msg),init=INIT.matcher(msg),q=QUALITY.matcher(msg);Sample s=null;
            if(m.find()){int i=Integer.parseInt(m.group(1)),r=Integer.parseInt(m.group(2));if(r>0&&r<=2000){s=new Sample(t,r,i,-1);pending.put(tid,s);}}
            else if(init.find()){int r=Integer.parseInt(init.group(1));if(r>0&&r<=2000){s=new Sample(t,r,-1,-1);pending.remove(tid);}}
            else if(q.find()){Sample x=pending.remove(tid);int i=Integer.parseInt(q.group(2));if(x!=null&&x.index==i&&t>=x.time&&t-x.time<=1000)s=new Sample(t,x.rate,i,Integer.parseInt(q.group(1)));}
            if(s!=null&&(latest==null||s.time>=latest.time))latest=s;
        }
        return latest;
    }
    static boolean confirms(Sample s,int mode,int pcm,long since){if(s==null||s.time<since||mode<0||mode>9)return false;if(mode==0)return s.quality==13&&s.rate>=400&&s.rate<=(pcm==8?1000:900);int expected=mode==9&&pcm!=8?900:RATES[mode];return s.quality==mode&&s.rate==expected;}
    static int selected(long quality){int i=(int)(quality&255);return (quality&0x8000L)!=0&&i<RATES.length?i:-1;}
    static String sampleRate(int i){switch(i){case 1:return "44.1";case 2:return "48";case 4:return "88.2";case 8:return "96";case 16:return "176.4";case 32:return "192";default:return "Unknown";}}
    static String bitDepth(int i){switch(i){case 1:return "16";case 2:return "24";case 4:return "32";default:return "Unknown";}}
}
LHDC_CONTROL_JAVA
cat > src/org/lhdc/qualitytest/RootSession.java <<'LHDC_CONTROL_JAVA'
package org.lhdc.qualitytest;
import java.io.*;
import java.util.UUID;
import java.util.concurrent.*;
import java.util.regex.*;
final class RootSession {
    private Process shell;private BufferedReader reader;private BufferedWriter writer;
    private final ScheduledExecutorService timer=Executors.newSingleThreadScheduledExecutor(r->{Thread t=new Thread(r);t.setDaemon(true);return t;});
    private static final Pattern RESULT=Pattern.compile("(?m)data=\"(LHDCCTL\\|[^\"\\r\\n]+)\"");
    static String result(String s)throws IOException{Matcher m=RESULT.matcher(s);if(!m.find())throw new IOException("No bridge response: "+s.trim());return m.group(1);}
    String run(String command)throws Exception{
        if(shell==null||!shell.isAlive()){close();shell=new ProcessBuilder("su").redirectErrorStream(true).start();reader=new BufferedReader(new InputStreamReader(shell.getInputStream(),"UTF-8"));writer=new BufferedWriter(new OutputStreamWriter(shell.getOutputStream(),"UTF-8"));}
        Process p=shell;String marker="LHDC_END_"+UUID.randomUUID().toString().replace("-","");
        ScheduledFuture<?> timeout=timer.schedule(()->p.destroyForcibly(),12,TimeUnit.SECONDS);
        try{writer.write(command+"\nprintf '\\n"+marker+" %s\\n' \"$?\"\n");writer.flush();StringBuilder out=new StringBuilder();String line;
            while((line=reader.readLine())!=null){if(line.startsWith(marker+" ")){if(!line.equals(marker+" 0"))throw new IOException("Root command failed: "+out);return out.toString();}if(out.length()<2000000)out.append(line).append('\n');}
            throw new IOException("Root session ended or timed out");
        }catch(Exception e){close();throw e;}finally{timeout.cancel(false);}
    }
    void close(){if(shell!=null)shell.destroyForcibly();shell=null;reader=null;writer=null;}
    void shutdown(){close();timer.shutdownNow();}
}
LHDC_CONTROL_JAVA
cat > AndroidManifest.xml <<'XML'
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="org.lhdc.qualitytest" android:versionCode="7" android:versionName="0.4.3-test5">
 <uses-sdk android:minSdkVersion="28" android:targetSdkVersion="34" />
 <application android:label="LHDC Control" android:hasCode="true" android:allowBackup="false">
  <activity android:name=".MainActivity" android:exported="true">
   <intent-filter>
    <action android:name="android.intent.action.MAIN" />
    <category android:name="android.intent.category.LAUNCHER" />
   </intent-filter>
  </activity>
  <meta-data android:name="xposedmodule" android:value="true" />
  <meta-data android:name="xposedminversion" android:value="82" />
  <meta-data android:name="xposeddescription" android:value="LHDC quality hooks and local bitrate controller" />
 </application>
</manifest>
XML
printf '%s\n' org.lhdc.qualitytest.Hook > assets/xposed_init
javac --release 8 -d stubclasses $(find stub -name '*.java')
jar cf stub.jar -C stubclasses .
javac --release 8 -classpath "stub.jar:$platform" -d classes $(find src -name '*.java')
jar cf hook.jar -C classes .
"$bt/d8" --min-api 28 --lib "$platform" --classpath stub.jar --output dex hook.jar
"$bt/aapt2" link -I "$platform" --manifest AndroidManifest.xml -A assets -o unsigned.apk
(cd dex && zip -q ../unsigned.apk classes.dex)
"$bt/zipalign" -f 4 unsigned.apk aligned.apk
"$bt/apksigner" sign --ks "$key" --ks-key-alias lhdctest --ks-pass pass:android --key-pass pass:android --out signed.apk aligned.apk
"$bt/apksigner" verify --print-certs signed.apk
mkdir -p "$(dirname "$output")"
cp signed.apk "$output"
echo "Built: $output (not installed)"

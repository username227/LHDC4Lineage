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
                    setResultData(handle(loader, i));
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
        LiveTelemetry.start();
        report("Control bridge registered (v4.3)");
    }

    private static Object call(Object obj, String name) throws Exception {
        return ServiceLookup.method(obj.getClass(),name).invoke(obj);
    }
    private static int number(Object obj, String name) throws Exception {
        return ((Number)call(obj, name)).intValue();
    }
    private static long specific(Object cfg, int n) throws Exception {
        return ((Number)call(cfg,"getCodecSpecific"+n)).longValue();
    }
    private static int formats(Object status,Object current) throws Exception {
        Object caps=call(status,"getCodecsSelectableCapabilities");
        if (!(caps instanceof Iterable<?>)) return 0;
        int mask=0, channel=number(current,"getChannelMode");
        for(Object cap:(Iterable<?>)caps) {
            if(cap==null || number(cap,"getCodecType")!=7) continue;
            mask |= FormatOptions.fromCapability(number(cap,"getSampleRate"),
                    number(cap,"getBitsPerSample"),number(cap,"getChannelMode"),channel);
        }
        return mask;
    }
    private static Object formatConfig(Class<?> cfg,Object current,int rate,int bits) throws Exception {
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
        return ctor.newInstance(codecType,1000000,rate,bits,number(current,"getChannelMode"),
                specific(current,1),specific(current,2),specific(current,3),specific(current,4));
    }
    private static String handle(ClassLoader loader, Intent request) throws Exception {
        int index=request.getIntExtra("index",-1);
        int wantedRate=request.getIntExtra("rate",-1), wantedBits=request.getIntExtra("bits",-1);
        boolean changeFormat=request.hasExtra("rate") || request.hasExtra("bits");
        if (index < -1 || index > 9) return "LHDCCTL|ERROR|InvalidIndex";
        if(changeFormat && (index!=-1 || FormatOptions.pair(wantedRate,wantedBits)==0))
            return "LHDCCTL|ERROR|InvalidFormat";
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
        if (changeFormat) {
            if(request.getIntExtra("pid",-1)!=android.os.Process.myPid()
                    || !request.hasExtra("peer") || request.getIntExtra("peer",0)!=device.hashCode()
                    || request.getIntExtra("from_rate",-1)!=rate || request.getIntExtra("from_bits",-1)!=bits)
                return "LHDCCTL|ERROR|AudioConnectionChanged";
            if(!FormatOptions.allows(formats(status,current),wantedRate,wantedBits))
                return "LHDCCTL|ERROR|FormatNotSelectable";
            if(rate==wantedRate && bits==wantedBits) return "LHDCCTL|UNCHANGED";
            Object wanted=formatConfig(cfg,current,wantedRate,wantedBits);
            if(number(wanted,"getCodecType")!=7) throw new IllegalStateException("Constructed codec is not LHDC");
            if(!device.equals(ServiceLookup.method(svc,"getActiveDevice").invoke(service))) return "LHDCCTL|OFF";
            Object latest=ServiceLookup.method(svc,"getCodecStatus",dev).invoke(service,device);
            Object latestCfg=latest==null?null:call(latest,"getCodecConfig");
            if(latestCfg==null || number(latestCfg,"getCodecType")!=7) return "LHDCCTL|OFF";
            if(number(latestCfg,"getSampleRate")!=rate || number(latestCfg,"getBitsPerSample")!=bits
                    || number(latestCfg,"getChannelMode")!=number(current,"getChannelMode"))
                return "LHDCCTL|ERROR|AudioFormatChanged";
            for(int n=1;n<=4;n++) if(specific(latestCfg,n)!=specific(current,n))
                return "LHDCCTL|ERROR|CodecParametersChanged";
            if(!FormatOptions.allows(formats(latest,latestCfg),wantedRate,wantedBits)
                    || !Boolean.TRUE.equals(ServiceLookup.method(latest.getClass(),"isCodecConfigSelectable",cfg).invoke(latest,wanted)))
                return "LHDCCTL|ERROR|FormatNotSelectable";
            report("Requesting PCM rate="+wantedRate+" bits="+wantedBits+" preserving quality=0x"+Long.toHexString(quality));
            ServiceLookup.method(svc,"setCodecConfigPreference",dev,cfg).invoke(service,device,wanted);
            return "LHDCCTL|SENT";
        }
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
        int mask=0;
        try { mask=formats(status,current); }
        catch(Exception e) { Log.w("LHDCControl","PCM capabilities unavailable",e); }
        return "LHDCCTL|ON|" + android.os.Process.myPid() + "|" + (playing?1:0) + "|"
                + Long.toHexString(quality) + "|" + rate + "|" + bits + "|" + device.hashCode() + "|" + mask
                + (request.getBooleanExtra("telemetry",false)?"|"+LiveTelemetry.report(rate,bits):"");
    }
}

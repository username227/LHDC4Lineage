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

#!/usr/bin/env bash
set -euo pipefail
# Builds a local test APK. Does not install it or modify the phone.
output="${1:-$PWD/LHDC-Quality-Test-v3.apk}"
output=$(realpath -m "$output")
for cmd in javac jar keytool zip; do command -v "$cmd" >/dev/null || { echo "Missing $cmd (JDK and zip required)" >&2; exit 1; }; done
sdk="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-/opt/android-sdk}}"
if [[ ! -d "$sdk/platforms" && -d "$HOME/Android/Sdk/platforms" ]]; then sdk="$HOME/Android/Sdk"; fi
bt=$(find "$sdk/build-tools" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort -V | tail -1 || true)
platform=$(find "$sdk/platforms" -name android.jar -type f 2>/dev/null | sort -V | tail -1 || true)
if [[ -z "$bt" || -z "$platform" ]]; then echo "Need Android SDK Build-Tools and one SDK Platform under $sdk (NDK alone is insufficient)." >&2; exit 1; fi
for cmd in aapt2 d8 zipalign apksigner; do [[ -x "$bt/$cmd" ]] || { echo "Missing $bt/$cmd" >&2; exit 1; }; done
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
        } catch(Throwable e){log("hook not fully installed: "+e);}
    }
}
JAVA
cat > AndroidManifest.xml <<'XML'
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="org.lhdc.qualitytest" android:versionCode="3" android:versionName="0.3">
 <uses-sdk android:minSdkVersion="28" android:targetSdkVersion="35" />
 <application android:label="LHDC Quality Test" android:hasCode="true" android:allowBackup="false">
  <meta-data android:name="xposedmodule" android:value="true" />
  <meta-data android:name="xposedminversion" android:value="82" />
  <meta-data android:name="xposeddescription" android:value="Test LHDC quality-only requests in the Bluetooth process" />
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
keydir="$HOME/.local/share/lhdc-quality-test"
mkdir -p "$keydir"; chmod 700 "$keydir"
key="$keydir/test.jks"
if [[ ! -f "$key" ]]; then (umask 077; keytool -genkeypair -keystore "$key" -storepass android -keypass android -alias lhdctest -keyalg RSA -keysize 2048 -validity 3650 -dname 'CN=Local LHDC Quality Test'); fi
mkdir -p "$(dirname "$output")"
"$bt/apksigner" sign --ks "$key" --ks-key-alias lhdctest --ks-pass pass:android --key-pass pass:android --out "$output" aligned.apk
"$bt/apksigner" verify "$output"
echo "Built: $output (not installed)"

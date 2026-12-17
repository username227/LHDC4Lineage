package org.lhdc.qualitytest;

import android.util.Log;
import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;

/** Bluetooth-process-owned telemetry; survives closing or force-stopping the UI.
 * Only parsed native reports are retained. Never writes a log file or changes the codec.
 */
final class LiveTelemetry {
    private static final String TAG="LHDCControl";
    private static volatile Telemetry.Tracker tracker;
    private static boolean started;
    private LiveTelemetry(){}
    static synchronized void start(){
        if(started)return;
        started=true;
        Thread worker=new Thread(LiveTelemetry::collect,"LHDC-telemetry");
        worker.setDaemon(true);
        worker.start();
    }
    static String report(int rate,int bits){
        Telemetry.Tracker t=tracker;
        return t==null||!t.observed()?"fallback":Telemetry.encode(t.sample(0,rate,bits));
    }
    private static void collect(){
        final int pid=android.os.Process.myPid();
        while(!Thread.currentThread().isInterrupted()){
            Process process=null;
            try{
                Telemetry.Tracker next=new Telemetry.Tracker(pid);
                String marker="telemetry-ready-"+System.nanoTime();
                process=new ProcessBuilder("/system/bin/logcat","-b","all","--pid="+pid,
                    "-v","epoch","bluetooth:I","bluetooth-a2dp:I",TAG+":I","*:S")
                    .redirectErrorStream(true).start();
                // Do not expose a partly replayed historical window. Publish only after
                // the stream reaches a unique marker emitted after starting the reader.
                Log.i(TAG,marker);
                try(BufferedReader in=new BufferedReader(new InputStreamReader(process.getInputStream(),StandardCharsets.UTF_8))){
                    String line;
                    while((line=in.readLine())!=null){
                        if(line.endsWith(TAG+": "+marker)){tracker=next;continue;}
                        next.accept(line);
                    }
                }
            }catch(Exception e){
                Log.w(TAG,"Live telemetry unavailable; using snapshot fallback",e);
            }finally{
                tracker=null;
                if(process!=null)process.destroy();
            }
            try{Thread.sleep(5000);}catch(InterruptedException e){Thread.currentThread().interrupt();return;}
        }
    }
}

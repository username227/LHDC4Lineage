package org.lhdc.qualitytest;

import java.nio.file.Files;
import java.nio.file.Paths;

public final class TelemetryTest {
    private static int checks;
    private static final String API="lhdcv5_encoder::lhdc_api::lhdc_api_internal: ";
    private static String line(String time,int pid,int tid,String tag,String msg){return time+" "+pid+" "+tid+" I "+tag+": "+msg+"\n";}
    private static String nativeLine(String time,String msg){return line(time,42,43,"bluetooth",API+msg);}
    private static String init(String time,int rate,int bits){return nativeLine(time,"Init Encoder: [sampleRate="+rate+" bit_per_sample="+bits+" bitrate=800");}
    private static String target(String time,int index,int rate){return nativeLine(time,"set target bitrate succeed (index:"+index+", bitrate:"+rate+")!");}
    private static String quality(String time,int index,int mode){return nativeLine(time,"set target quality succeed: quality_index:"+mode+" bitrate_inx:"+index);}
    private static String pair(String time,int index,int rate,int mode){return target(time,index,rate)+quality(time,index,mode);}
    private static String boundary(String time,String msg){return line(time,42,43,"bluetooth-a2dp",msg);}
    private static Telemetry.Sample latest(String logs){return Telemetry.latest(logs,42,0,2,1);}
    private static void check(boolean ok,String why){checks++;if(!ok)throw new AssertionError(why);}
    public static void main(String[] args)throws Exception{
        String fixed=init("100.000",48000,16)+pair("100.001",7,800,7);
        String reset=boundary("101.000","system/btif/src/btif_a2dp_source.cc:682 btif_a2dp_source_cleanup_codec_delayed: state=STATE_RUNNING");
        String peer=boundary("101.000","system/btif/co/bta_av_co.cc:695 SetActivePeer: peer_address=xx:xx:xx:xx:xx:xx");
        check(Telemetry.confirms(latest(fixed),7,2,0),"fixed report");
        check(latest(fixed+reset)==null,"cleanup invalidates fixed report");
        check(latest(fixed+peer)==null,"peer change invalidates fixed report");
        check(latest(fixed+reset+quality("101.001",7,7))==null,"orphan quality after reset");
        check(latest(fixed+reset+pair("101.001",7,800,7))==null,"late report before reinit");
        check(latest(fixed+peer+init("102.000",96000,16)+pair("102.001",7,800,7))==null,"different PCM rate");
        check(latest(fixed+peer+init("102.000",48000,24)+pair("102.001",7,800,7))==null,"different PCM depth");
        String newSession=fixed+reset+peer+init("102.000",48000,16)+pair("102.001",5,600,5);
        check(Telemetry.confirms(latest(newSession),5,2,0),"reinitialized session");
        check(!Telemetry.confirms(latest(newSession),7,2,0),"mode mismatch");
        check(Telemetry.latest(newSession,42,103000,2,1)==null,"freshness floor");
        check(Telemetry.latest(newSession,99,0,2,1)==null,"other PID");
        check(!Telemetry.confirms(latest(fixed+target("103.000",5,600)),5,2,0),"unpaired target");
        check(!Telemetry.confirms(latest(fixed+target("103.000",5,600)+line("103.001",42,44,"bluetooth",API+"set target quality succeed: quality_index:5 bitrate_inx:5")),5,2,0),"cross-thread pair");
        check(!Telemetry.confirms(latest(fixed+target("103.000",5,600)+quality("104.001",5,5)),5,2,0),"expired pair");
        check(Telemetry.latest(fixed+target("103.000",5,600)+quality("103.001",5,5),42,103001,2,1)==null,"target precedes freshness floor");
        String adaptive=init("110.000",48000,16)+pair("110.001",3,400,13)+pair("115.000",4,500,13)+pair("120.000",8,900,13)+pair("121.000",7,800,13);
        check(Telemetry.confirms(latest(adaptive),0,2,0)&&latest(adaptive).rate==800,"adaptive up/down");
        check(Telemetry.confirms(latest(init("110.000",48000,16)+pair("110.001",8,900,9)),9,2,0),"1000 cap at 48 kHz");
        check(Telemetry.confirms(Telemetry.latest(init("110.000",96000,24)+pair("110.001",9,1000,9),42,0,8,2),9,8,0),"1000 at 96 kHz");
        // Replay the actual report pair from the intermittent blank-display case.
        String captured="         1797312178.571 13899 13952 I bluetooth: lhdcv5_encoder::lhdc_api::lhdc_api_internal: set target bitrate succeed (index:8, bitrate:900)!\n"
            +"         1797312178.572 13899 13952 I bluetooth: lhdcv5_encoder::lhdc_api: set target quality succeed: quality_index:13 bitrate_inx:8\n"
            +"         1797312179.511 13899 13952 I bluetooth: lhdcv5_encoder::lhdc_api::lhdc_api_internal: set target bitrate succeed (index:7, bitrate:800)!\n"
            +"         1797312179.512 13899 13952 I bluetooth: lhdcv5_encoder::lhdc_api: set target quality succeed: quality_index:13 bitrate_inx:7\n";
        Telemetry.Tracker stream=new Telemetry.Tracker(13899);
        for(String l:captured.split("\n"))stream.accept(l);
        check(Telemetry.latest("",13899,0,2,1)==null,"snapshot loses report when log rotates");
        check(Telemetry.confirms(stream.sample(0,2,1),0,2,0)&&stream.sample(0,2,1).rate==800,"stream retains 800 after log rotation/UI restart");
        check(Telemetry.confirms(Telemetry.decode(Telemetry.encode(stream.sample(0,2,1))),0,2,0),"bridge report round trip");
        check(!Telemetry.confirms(stream.sample(0,2,1),0,2,1797312180000L),"old report cannot confirm new request");
        check(Telemetry.decode("none")==null&&Telemetry.decode("fallback")==null&&Telemetry.decode("bad,1,2,3")==null,"invalid bridge samples");
        stream.accept(line("1797312181.000",13899,13952,"bluetooth-a2dp","btif_a2dp_source_cleanup_codec_delayed:"));
        check(stream.sample(0,2,1)==null&&stream.observed(),"stream invalidates immediately on cleanup");
        for(String l:captured.split("\n"))stream.accept(l);
        check(stream.sample(0,2,1)==null,"stream rejects late reports before reinitialization");
        Telemetry.Tracker fixedStream=new Telemetry.Tracker(42);
        for(String l:fixed.split("\n"))fixedStream.accept(l);
        check(Telemetry.confirms(fixedStream.sample(0,2,1),7,2,0),"fixed report persists with no further logs");
        check(fixedStream.sample(0,8,1)==null,"wrong format rejected");
        fixedStream.accept(peer.trim());
        check(fixedStream.sample(0,2,1)==null,"stream invalidates peer change");
        for(String l:(init("102.000",48000,16)+pair("102.001",5,600,5)).split("\n"))fixedStream.accept(l);
        check(Telemetry.confirms(fixedStream.sample(0,2,1),5,2,0),"stream recovers on reinit");
        check(new Telemetry.Tracker(42).sample(0,2,1)==null,"reader restart cannot inherit stale reports");
        if(args.length>0){
            Telemetry.Sample replay=Telemetry.latest(new String(Files.readAllBytes(Paths.get(args[0])),java.nio.charset.StandardCharsets.UTF_8),4145,0,2,1);
            check(Telemetry.confirms(replay,0,2,0)&&replay.rate==800,"G84 captured adaptive replay");
        }
        System.out.println("PASS: "+checks+" telemetry checks");
    }
}

package org.lhdc.qualitytest;
import java.util.regex.*;
import java.math.BigDecimal;
import java.util.HashMap;
final class Telemetry {
    static final int[] RATES={0,256,320,400,500,600,700,800,900,1000};
    static final String[] LABELS={"Adaptive","256 kbps","320 kbps","400 kbps","500 kbps","600 kbps","700 kbps","800 kbps","900 kbps","1000 kbps"};
    private static final Pattern LINE=Pattern.compile("^\\s*(\\d+\\.\\d+)\\s+(\\d+)\\s+(\\d+)\\s+[VDIWEF]\\s+(bluetooth(?:-a2dp)?)\\s*:\\s+(.*)$");
    private static final Pattern TARGET=Pattern.compile("set target bitrate succeed \\(index:\\s*(\\d+),\\s*bitrate:\\s*(\\d+)\\)");
    private static final Pattern INIT=Pattern.compile("Init Encoder:.*?sampleRate=(\\d+) bit_per_sample=(\\d+) bitrate=(\\d+)");
    private static final Pattern QUALITY=Pattern.compile("set target quality succeed:\\s*quality_index:\\s*(\\d+)\\s+bitrate_inx:\\s*(\\d+)");
    static final class Sample {final long time;final int rate,index,quality;Sample(long t,int r,int i,int q){time=t;rate=r;index=i;quality=q;}}
    // Retain only the latest report and pending pairs, not the log history.
    // The tracker can consume a snapshot or a continuous stream.
    static final class Tracker {
        private final int pid;
        private Sample latest;
        private boolean blocked,observed;
        private int hz=-1,depth=-1;
        private final HashMap<Integer,Sample> pending=new HashMap<>();
        Tracker(int pid){this.pid=pid;}
        synchronized boolean observed(){return observed;}
        synchronized void accept(String line){
            Matcher l=LINE.matcher(line);if(!l.find()||Integer.parseInt(l.group(2))!=pid)return;
            long t=new BigDecimal(l.group(1)).movePointRight(3).longValue();
            int tid=Integer.parseInt(l.group(3));String tag=l.group(4),msg=l.group(5);
            if("bluetooth-a2dp".equals(tag)){
                if(msg.contains("btif_a2dp_source_cleanup_codec_delayed:") ||
                   (msg.contains("bta_av_co.cc:") && msg.contains("SetActivePeer:"))){
                    latest=null;pending.clear();blocked=true;observed=true;
                }
                return;
            }
            if(!msg.contains("lhdcv5_encoder::lhdc_api"))return;
            Matcher m=TARGET.matcher(msg),init=INIT.matcher(msg),q=QUALITY.matcher(msg);Sample s=null;
            if(init.find()){
                latest=null;pending.clear();blocked=false;observed=true;
                hz=Integer.parseInt(init.group(1));depth=Integer.parseInt(init.group(2));
                return;
            }
            if(blocked)return;
            pending.values().removeIf(x->t-x.time>1000);
            if(m.find()){
                observed=true;
                int i=Integer.parseInt(m.group(1)),r=Integer.parseInt(m.group(2));
                pending.remove(tid);
                if(r>0&&r<=2000){s=new Sample(t,r,i,-1);if(pending.size()>=32)pending.clear();pending.put(tid,s);}
            }else if(q.find()){
                observed=true;
                Sample x=pending.remove(tid);int i=Integer.parseInt(q.group(2));
                if(x!=null&&x.index==i&&t>=x.time&&t-x.time<=1000)s=new Sample(x.time,x.rate,i,Integer.parseInt(q.group(1)));
            }
            if(s!=null&&(latest==null||s.time>=latest.time))latest=s;
        }
        synchronized Sample sample(long since,int pcm,int bits){
            if(blocked||(hz!=-1&&(hz!=sampleRateHz(pcm)||depth!=bitDepthValue(bits))))return null;
            return latest!=null&&latest.time>=since?latest:null;
        }
    }
    static Sample latest(String logs,int pid,long since,int pcm,int bits){
        Tracker tracker=new Tracker(pid);
        for(String line:logs.split("\n"))tracker.accept(line);
        return tracker.sample(since,pcm,bits);
    }
    static String encode(Sample s){
        return s==null?"none":s.time+","+s.rate+","+s.index+","+s.quality;
    }
    static Sample decode(String value){
        String[] f=value.split(",");
        if(f.length!=4)return null;
        try{
            long t=Long.parseLong(f[0]);int r=Integer.parseInt(f[1]),i=Integer.parseInt(f[2]),q=Integer.parseInt(f[3]);
            return t>0&&r>0&&r<=2000&&i>=0&&q>=-1?new Sample(t,r,i,q):null;
        }catch(NumberFormatException e){return null;}
    }
    private static int sampleRateHz(int pcm){switch(pcm){case 1:return 44100;case 2:return 48000;case 4:return 88200;case 8:return 96000;case 16:return 176400;case 32:return 192000;default:return -1;}}
    private static int bitDepthValue(int bits){switch(bits){case 1:return 16;case 2:return 24;case 4:return 32;default:return -1;}}
    static boolean confirms(Sample s,int mode,int pcm,long since){if(s==null||s.time<since||mode<0||mode>9)return false;if(mode==0)return s.quality==13&&s.rate>=400&&s.rate<=(pcm==8?1000:900);int expected=mode==9&&pcm!=8?900:RATES[mode];return s.quality==mode&&s.rate==expected;}
    static int selected(long quality){int i=(int)(quality&255);return (quality&0x8000L)!=0&&i<RATES.length?i:-1;}
    static String sampleRate(int i){switch(i){case 1:return "44.1";case 2:return "48";case 4:return "88.2";case 8:return "96";case 16:return "176.4";case 32:return "192";default:return "Unknown";}}
    static String bitDepth(int i){switch(i){case 1:return "16";case 2:return "24";case 4:return "32";default:return "Unknown";}}
}

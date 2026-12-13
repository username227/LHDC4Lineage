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
    // Scan the complete retained window, including lifecycle events before the freshness floor.
    // Never carry an encoder report over a cleanup, peer change or incompatible initialization.
    static Sample latest(String logs,int pid,long since,int pcm,int bits){
        Sample latest=null;
        boolean blocked=false;
        HashMap<Integer,Sample> pending=new HashMap<>();
        for(String line:logs.split("\n")){
            Matcher l=LINE.matcher(line);if(!l.find()||Integer.parseInt(l.group(2))!=pid)continue;
            long t=new BigDecimal(l.group(1)).movePointRight(3).longValue();
            int tid=Integer.parseInt(l.group(3));String tag=l.group(4),msg=l.group(5);
            if("bluetooth-a2dp".equals(tag)){
                if(msg.contains("btif_a2dp_source_cleanup_codec_delayed:") ||
                   (msg.contains("bta_av_co.cc:") && msg.contains("SetActivePeer:"))){
                    latest=null;pending.clear();blocked=true;
                }
                continue;
            }
            if(!msg.contains("lhdcv5_encoder::lhdc_api"))continue;
            Matcher m=TARGET.matcher(msg),init=INIT.matcher(msg),q=QUALITY.matcher(msg);Sample s=null;
            if(init.find()){
                latest=null;pending.clear();
                blocked=Integer.parseInt(init.group(1))!=sampleRateHz(pcm) || Integer.parseInt(init.group(2))!=bitDepthValue(bits);
                // Initialization alone is not confirmation of the negotiated quality mode.
                continue;
            }
            if(blocked)continue;
            if(m.find()){
                int i=Integer.parseInt(m.group(1)),r=Integer.parseInt(m.group(2));
                pending.remove(tid);
                if(r>0&&r<=2000){s=new Sample(t,r,i,-1);pending.put(tid,s);}
            }else if(q.find()){
                Sample x=pending.remove(tid);int i=Integer.parseInt(q.group(2));
                if(x!=null&&x.index==i&&t>=x.time&&t-x.time<=1000)s=new Sample(x.time,x.rate,i,Integer.parseInt(q.group(1)));
            }
            if(s!=null&&(latest==null||s.time>=latest.time))latest=s;
        }
        return latest!=null&&latest.time>=since?latest:null;
    }
    private static int sampleRateHz(int pcm){switch(pcm){case 1:return 44100;case 2:return 48000;case 4:return 88200;case 8:return 96000;case 16:return 176400;case 32:return 192000;default:return -1;}}
    private static int bitDepthValue(int bits){switch(bits){case 1:return 16;case 2:return 24;case 4:return 32;default:return -1;}}
    static boolean confirms(Sample s,int mode,int pcm,long since){if(s==null||s.time<since||mode<0||mode>9)return false;if(mode==0)return s.quality==13&&s.rate>=400&&s.rate<=(pcm==8?1000:900);int expected=mode==9&&pcm!=8?900:RATES[mode];return s.quality==mode&&s.rate==expected;}
    static int selected(long quality){int i=(int)(quality&255);return (quality&0x8000L)!=0&&i<RATES.length?i:-1;}
    static String sampleRate(int i){switch(i){case 1:return "44.1";case 2:return "48";case 4:return "88.2";case 8:return "96";case 16:return "176.4";case 32:return "192";default:return "Unknown";}}
    static String bitDepth(int i){switch(i){case 1:return "16";case 2:return "24";case 4:return "32";default:return "Unknown";}}
}

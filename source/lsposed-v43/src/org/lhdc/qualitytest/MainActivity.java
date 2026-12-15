package org.lhdc.qualitytest;
import android.app.Activity;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.content.res.Configuration;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.view.View;
import android.view.ViewGroup;
import android.widget.*;
import java.io.*;
import java.util.concurrent.*;


public final class MainActivity extends Activity {
    private final Handler ui=new Handler(Looper.getMainLooper());
    private final ExecutorService worker=Executors.newSingleThreadExecutor();
    private final RootSession root=new RootSession();
    private TextView connection,actual,detail,mode,format,feedback;
    private Spinner choices,rateChoices,bitChoices;
    private Button apply,applyFormat;
    private TextView formatFeedback;
    private int pcmMask,pcmRate,pcmBits,pcmPid,pcmPeer,shownDepthMask=-1;
    private int[] rateValues=new int[0],bitValues=new int[0];
    private boolean formatPending;
    private int pendingRate,pendingBits,pendingMode,pendingPid,pendingPeer;
    private long formatTime;
    private boolean foreground,active,polling,requesting;
    private long generation, requestTime, since, lastPoll;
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
        l.setPadding(dp(20),dp(24),dp(20),dp(24));
        l.setFocusableInTouchMode(true);l.setDescendantFocusability(ViewGroup.FOCUS_BEFORE_DESCENDANTS);
        TextView title=text(l,"LHDC Control",24);title.setTypeface(null,Typeface.BOLD);
        connection=text(l,"Checking Bluetooth…",16);
        space(l,12);
        actual=text(l,"— kbps",44);actual.setTypeface(null,Typeface.BOLD);
        detail=text(l,"Waiting for encoder report",14);
        space(l,16);
        mode=text(l,"Selected mode: —",18);
        format=text(l,"Audio format: —",16);
        space(l,24);
        TextView choiceLabel=text(l,"Choose bitrate mode",16);
        choiceLabel.setTypeface(null,Typeface.BOLD);
        space(l,4);
        // Keep the platform spinner background and dropdown arrow inside an outlined field.
        LinearLayout field=new LinearLayout(this);
        field.setOrientation(LinearLayout.VERTICAL);
        GradientDrawable outline=new GradientDrawable();
        outline.setColor(android.graphics.Color.TRANSPARENT);
        outline.setCornerRadius(dp(8));
        outline.setStroke(dp(1),dark?0xff888888:0xff777777);
        field.setBackground(outline);
        field.setPadding(dp(8),0,dp(8),0);
        l.addView(field,new LinearLayout.LayoutParams(-1,-2));
        choices=new Spinner(this,Spinner.MODE_DROPDOWN);
        choices.setId(View.generateViewId());
        choiceLabel.setLabelFor(choices.getId());
        choices.setMinimumHeight(dp(52));
        ArrayAdapter<String> a=new ArrayAdapter<>(this,android.R.layout.simple_spinner_item,Telemetry.LABELS);
        a.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item);
        choices.setAdapter(a);
        field.addView(choices,new LinearLayout.LayoutParams(-1,-2));
        space(l,12);
        apply=new Button(this);apply.setText("Apply bitrate");apply.setMinHeight(dp(48));l.addView(apply);apply.setOnClickListener(v->request());
        space(l,4);
        feedback=text(l,"",15);
        space(l,12);
        text(l,"1,000 kbps requires 96 kHz; at 44.1/48 kHz it is capped at 900.",13);
        space(l,20);
        rateChoices=outlinedSpinner(l,"Sample rate",dark);
        space(l,8);
        bitChoices=outlinedSpinner(l,"Bit depth",dark);
        rateChoices.setOnItemSelectedListener(new android.widget.AdapterView.OnItemSelectedListener(){
            @Override public void onItemSelected(AdapterView<?> p,View v,int position,long id){
                updateDepthChoices(value(bitChoices,bitValues));controls();
            }
            @Override public void onNothingSelected(AdapterView<?> p){controls();}
        });
        bitChoices.setOnItemSelectedListener(new android.widget.AdapterView.OnItemSelectedListener(){
            @Override public void onItemSelected(AdapterView<?> p,View v,int position,long id){controls();}
            @Override public void onNothingSelected(AdapterView<?> p){controls();}
        });
        space(l,12);
        applyFormat=new Button(this);applyFormat.setText("Apply audio format");applyFormat.setMinHeight(dp(48));
        l.addView(applyFormat);applyFormat.setOnClickListener(v->requestFormat());
        formatFeedback=text(l,"Connect using LHDCv5 to view available formats.",14);
        ScrollView scroll=new ScrollView(this);scroll.setFillViewport(true);scroll.addView(l);setContentView(scroll);l.requestFocus();scroll.post(()->scroll.scrollTo(0,0));
        controls();
    }
    private int dp(int value){return Math.round(value*getResources().getDisplayMetrics().density);}
    private void space(LinearLayout l,int height){l.addView(new Space(this),new LinearLayout.LayoutParams(1,dp(height)));}
    private TextView text(LinearLayout l,String s,int sp){TextView v=new TextView(this);v.setText(s);v.setTextSize(sp);int pad=(int)(4*getResources().getDisplayMetrics().density);v.setPadding(0,pad,0,pad);l.addView(v,new LinearLayout.LayoutParams(-1,-2));return v;}
    private Spinner outlinedSpinner(LinearLayout l,String label,boolean dark){
        TextView name=text(l,label,16);name.setTypeface(null,Typeface.BOLD);space(l,4);
        LinearLayout field=new LinearLayout(this);field.setOrientation(LinearLayout.VERTICAL);
        GradientDrawable outline=new GradientDrawable();outline.setColor(android.graphics.Color.TRANSPARENT);
        outline.setCornerRadius(dp(8));outline.setStroke(dp(1),dark?0xff888888:0xff777777);
        field.setBackground(outline);field.setPadding(dp(8),0,dp(8),0);
        l.addView(field,new LinearLayout.LayoutParams(-1,-2));
        Spinner s=new Spinner(this,Spinner.MODE_DROPDOWN);s.setId(View.generateViewId());
        name.setLabelFor(s.getId());s.setMinimumHeight(dp(52));field.addView(s,new LinearLayout.LayoutParams(-1,-2));return s;
    }
    private int value(Spinner spinner,int[] values){
        int pos=spinner.getSelectedItemPosition();return pos>=0&&pos<values.length?values[pos]:-1;
    }
    private void setOptions(Spinner spinner,int[] values,int prefer,boolean rate){
        String[] labels=new String[values.length];int pos=0;
        for(int n=0;n<values.length;n++){
            labels[n]=rate?Telemetry.sampleRate(values[n])+" kHz":Telemetry.bitDepth(values[n])+" bit";
            if(values[n]==prefer)pos=n;
        }
        ArrayAdapter<String> adapter=new ArrayAdapter<>(this,android.R.layout.simple_spinner_item,labels);
        adapter.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item);spinner.setAdapter(adapter);
        if(values.length>0)spinner.setSelection(pos);
    }
    private void updateDepthChoices(int prefer){
        int mask=FormatOptions.depthMask(pcmMask,value(rateChoices,rateValues));
        if(mask==shownDepthMask)return;
        shownDepthMask=mask;bitValues=new int[Integer.bitCount(mask)];
        int i=0;for(int v:FormatOptions.DEPTHS)if((mask&v)!=0)bitValues[i++]=v;
        setOptions(bitChoices,bitValues,prefer,false);
    }
    private void updateFormats(int mask,int rate,int bits,int pid,int peer){
        if(mask==pcmMask&&rate==pcmRate&&bits==pcmBits&&pid==pcmPid&&peer==pcmPeer)return;
        pcmMask=mask;pcmRate=rate;pcmBits=bits;pcmPid=pid;pcmPeer=peer;
        int count=0;for(int v:FormatOptions.RATES)if(FormatOptions.depthMask(mask,v)!=0)count++;
        rateValues=new int[count];int i=0;
        for(int v:FormatOptions.RATES)if(FormatOptions.depthMask(mask,v)!=0)rateValues[i++]=v;
        setOptions(rateChoices,rateValues,rate,true);
        shownDepthMask=-1;updateDepthChoices(bits);
        if(!formatPending&&!requesting)formatFeedback.setText(mask==0?"Selectable LHDC formats unavailable.":"Select a supported audio format.");
    }
    private void controls(){
        boolean yes=active&&!requesting&&pending<0&&!formatPending;
        choices.setEnabled(yes);apply.setEnabled(yes);
        rateChoices.setEnabled(yes&&rateValues.length>0);bitChoices.setEnabled(yes&&bitValues.length>0);
        applyFormat.setEnabled(yes&&FormatOptions.allows(pcmMask,value(rateChoices,rateValues),value(bitChoices,bitValues)));
    }
    @Override protected void onStart(){super.onStart();foreground=true;generation++;active=false;formatPending=false;updateFormats(0,0,0,0,0);formatFeedback.setText("Connect using LHDCv5 to view available formats.");pending=-1;selected=-1;session="";since=0;lastPoll=0;sample=null;feedback.setText("");connection.setText("Checking Bluetooth…");actual.setText("— kbps");mode.setText("Selected mode: —");format.setText("Audio format: —");detail.setText("Waiting for encoder report");controls();refresh();}
    @Override protected void onStop(){foreground=false;generation++;ui.removeCallbacks(tick);worker.execute(()->root.close());super.onStop();}
    @Override protected void onDestroy(){worker.execute(()->root.shutdown());worker.shutdown();super.onDestroy();}
    private static String broadcast(int i){return "/system/bin/am broadcast --user 0 --receiver-foreground -a org.lhdc.qualitytest.CONTROL_V4 -p com.android.bluetooth --ei index "+i;}
    private static String statusCommand(){return broadcast(-1)+" --ez telemetry true";}
    private static boolean snapshotNeeded(String[] f){return f.length==8||f.length==9||(f.length==10&&"fallback".equals(f[9]));}
    private void refresh(){
        if(!foreground||polling||requesting)return;polling=true;long g=generation;
        worker.execute(()->{long pollStarted=System.currentTimeMillis();String state=null,logs="",err=null;
            try{state=RootSession.result(root.run(statusCommand()));String[] f=state.split("\\|");
                if(snapshotNeeded(f)&&"ON".equals(f[1])&&"1".equals(f[3])){
                    int pid=Integer.parseInt(f[2]);if(pid<=0)throw new IOException("Invalid Bluetooth PID");
                    logs=root.run("/system/bin/logcat -b all -d --pid="+pid+" -v epoch bluetooth:I bluetooth-a2dp:I '*:S' | grep -E 'lhdcv5_encoder::lhdc_api|btif_a2dp_source_cleanup_codec_delayed:|bta_av_co.cc:.*SetActivePeer:' | tail -n 1200");
                    // Do not pair a log window with a connection that changed during collection.
                    String after=RootSession.result(root.run(statusCommand()));
                    if(!state.equals(after)){state=after;logs="";}
                }
            }catch(Exception e){err=e.toString();}
            final String s=state,t=logs,error=err;
            ui.post(()->{polling=false;if(foreground&&generation==g&&!requesting){render(s,t,error);lastPoll=pollStarted;schedule();}else if(foreground&&!requesting)refresh();});
        });
    }
    private void schedule(){ui.removeCallbacks(tick);if(foreground)ui.postDelayed(tick,1500);}
    private void render(String s,String logs,String err){
        if(err!=null||s==null){clear("Unavailable: "+err);return;}
        String[] f=s.split("\\|");if((f.length!=8&&f.length!=9&&f.length!=10)||!"ON".equals(f[1])){clear(s.contains("ERROR")?s:"LHDCv5 is not active");return;}
        try{
            int pid=Integer.parseInt(f[2]),sel=Telemetry.selected(Long.parseLong(f[4],16)),rate=Integer.parseInt(f[5]),bits=Integer.parseInt(f[6]);boolean playing="1".equals(f[3]);
            int peer=Integer.parseInt(f[7]),mask=f.length>=9?Integer.parseInt(f[8])&255:0;
            updateFormats(mask,rate,bits,pid,peer);
            String key=f[2]+"/"+f[5]+"/"+f[6]+"/"+f[7];
            if(!key.equals(session)){if(!session.isEmpty()){since=Math.max(since,lastPoll);sample=null;if(pending>=0){feedback.setText("Audio configuration changed; request not confirmed");pending=-1;}}session=key;}
            if(selected!=sel){if(selected>=0&&pending!=sel){since=Math.max(since,lastPoll);sample=null;}selected=sel;if(pending<0&&sel>=0)choices.setSelection(sel);}
            connection.setText(playing?"LHDCv5 • Playing":"LHDCv5 • Idle");
            mode.setText("Selected mode: "+(sel>=0?Telemetry.LABELS[sel]:"Unknown (0x"+f[4]+")"));
            format.setText(Telemetry.sampleRate(rate)+" kHz / "+Telemetry.bitDepth(bits)+" bit");
            if(!playing){sample=null;actual.setText("— kbps");detail.setText("Playback idle");}
            else{
                Telemetry.Sample x=snapshotNeeded(f)?Telemetry.latest(logs,pid,since,rate,bits):Telemetry.decode(f[9]);
                sample=Telemetry.confirms(x,sel,rate,since)?x:null;
                actual.setText(sample==null?"— kbps":sample.rate+" kbps");
                detail.setText(sample==null?"Waiting for native encoder report":"Last encoder-reported bitrate • "+Math.max(0,(System.currentTimeMillis()-sample.time)/1000)+" s ago");
            }
            if(pending>=0){
                if(sel==pending&&playing&&Telemetry.confirms(sample,pending,rate,requestTime)){
                    feedback.setText("Confirmed: "+Telemetry.LABELS[pending]+" → "+sample.rate+" kbps");pending=-1;
                }else if(System.currentTimeMillis()-requestTime>15000){feedback.setText("Not confirmed: "+Telemetry.LABELS[pending]+"; Bluetooth mode is "+(sel<0?"unknown":Telemetry.LABELS[sel])+". "+(sample==null?"No fresh encoder report.":"Encoder reported "+sample.rate+" kbps."));pending=-1;}
                else feedback.setText("Waiting for "+Telemetry.LABELS[pending]+" confirmation…");
            }
            if(formatPending){
                if(pid!=pendingPid||peer!=pendingPeer){
                    formatPending=false;formatFeedback.setText("Audio connection changed; format not confirmed.");
                }else if(rate==pendingRate&&bits==pendingBits){
                    formatPending=false;
                    formatFeedback.setText("Confirmed: "+Telemetry.sampleRate(rate)+" kHz / "+Telemetry.bitDepth(bits)+" bit"
                        +(sel!=pendingMode?". Bitrate mode changed; check the selected mode.":"."));
                }else if(System.currentTimeMillis()-formatTime>15000){
                    formatPending=false;formatFeedback.setText("Format not confirmed; Bluetooth is still "+Telemetry.sampleRate(rate)+" kHz / "+Telemetry.bitDepth(bits)+" bit.");
                }
            }
            active=true;controls();
        }catch(Exception e){clear("Cannot decode Bluetooth status: "+e);}
    }
    private void clear(String msg){active=false;controls();connection.setText(msg);actual.setText("— kbps");mode.setText("Selected mode: —");format.setText("Audio format: —");detail.setText("No current encoder report");since=Math.max(since,lastPoll);session="";sample=null;if(pending>=0){feedback.setText("Request not confirmed: "+msg);pending=-1;}selected=-1;updateFormats(0,0,0,0,0);if(formatPending&&System.currentTimeMillis()-formatTime>15000){formatPending=false;formatFeedback.setText("Audio format not confirmed: "+msg);}controls();}
    private void request(){
        if(!active||requesting||pending>=0||formatPending)return;final int index=choices.getSelectedItemPosition();if(index<0||index>9)return;
        if(index==selected){feedback.setText("Already selected; encoder readout is independent.");return;}
        requesting=true;controls();ui.removeCallbacks(tick);feedback.setText("Sending "+Telemetry.LABELS[index]+"…");final long g=generation;
        worker.execute(()->{String msg;long start=System.currentTimeMillis();try{msg=RootSession.result(root.run(broadcast(index)));}catch(Exception e){msg="Error: "+e;}final String result=msg;
            ui.post(()->{requesting=false;if(!foreground)return;if(generation!=g){refresh();return;}if(result.equals("LHDCCTL|SENT")){pending=index;requestTime=start;since=start;sample=null;actual.setText("— kbps");detail.setText("Waiting for native encoder report");feedback.setText("Waiting for native encoder confirmation…");}else feedback.setText("Not applied: "+result);controls();refresh();});
        });
    }
    private void requestFormat(){
        if(!active||requesting||pending>=0||formatPending)return;
        final int rate=value(rateChoices,rateValues),bits=value(bitChoices,bitValues);
        if(!FormatOptions.allows(pcmMask,rate,bits))return;
        if(rate==pcmRate&&bits==pcmBits){formatFeedback.setText("Audio format already selected.");return;}
        final int pid=pcmPid,peer=pcmPeer,previousMode=selected;
        final String cmd=broadcast(-1)+" --ei rate "+rate+" --ei bits "+bits
            +" --ei pid "+pid+" --ei peer "+peer+" --ei from_rate "+pcmRate+" --ei from_bits "+pcmBits;
        requesting=true;controls();ui.removeCallbacks(tick);formatFeedback.setText("Sending audio format request…");
        final long g=generation;
        worker.execute(()->{String msg;long start=System.currentTimeMillis();
            try{msg=RootSession.result(root.run(cmd));}catch(Exception e){msg="Error: "+e;}
            final String result=msg;
            ui.post(()->{requesting=false;if(!foreground)return;if(generation!=g){refresh();return;}
                if(result.equals("LHDCCTL|SENT")){
                    formatPending=true;pendingRate=rate;pendingBits=bits;pendingMode=previousMode;
                    pendingPid=pid;pendingPeer=peer;formatTime=start;since=start;sample=null;
                    actual.setText("— kbps");detail.setText("Waiting for native encoder report");
                    formatFeedback.setText("Waiting for negotiated audio format…");
                }else if(result.equals("LHDCCTL|UNCHANGED"))formatFeedback.setText("Audio format already selected.");
                else formatFeedback.setText("Format not applied: "+result);
                controls();refresh();
            });
        });
    }
}

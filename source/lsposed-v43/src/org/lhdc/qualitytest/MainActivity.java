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
    private Spinner choices;
    private Button apply;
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
        ScrollView scroll=new ScrollView(this);scroll.setFillViewport(true);scroll.addView(l);setContentView(scroll);l.requestFocus();scroll.post(()->scroll.scrollTo(0,0));
        controls();
    }
    private int dp(int value){return Math.round(value*getResources().getDisplayMetrics().density);}
    private void space(LinearLayout l,int height){l.addView(new Space(this),new LinearLayout.LayoutParams(1,dp(height)));}
    private TextView text(LinearLayout l,String s,int sp){TextView v=new TextView(this);v.setText(s);v.setTextSize(sp);int pad=(int)(4*getResources().getDisplayMetrics().density);v.setPadding(0,pad,0,pad);l.addView(v,new LinearLayout.LayoutParams(-1,-2));return v;}
    private void controls(){boolean yes=active&&!requesting&&pending<0;choices.setEnabled(yes);apply.setEnabled(yes);}
    @Override protected void onStart(){super.onStart();foreground=true;generation++;active=false;pending=-1;selected=-1;session="";since=0;lastPoll=0;sample=null;feedback.setText("");connection.setText("Checking Bluetooth…");actual.setText("— kbps");mode.setText("Selected mode: —");format.setText("Audio format: —");detail.setText("Waiting for encoder report");controls();refresh();}
    @Override protected void onStop(){foreground=false;generation++;ui.removeCallbacks(tick);worker.execute(()->root.close());super.onStop();}
    @Override protected void onDestroy(){worker.execute(()->root.shutdown());worker.shutdown();super.onDestroy();}
    private static String broadcast(int i){return "/system/bin/am broadcast --user 0 --receiver-foreground -a org.lhdc.qualitytest.CONTROL_V4 -p com.android.bluetooth --ei index "+i;}
    private void refresh(){
        if(!foreground||polling||requesting)return;polling=true;long g=generation;
        worker.execute(()->{long pollStarted=System.currentTimeMillis();String state=null,logs="",err=null;
            try{state=RootSession.result(root.run(broadcast(-1)));String[] f=state.split("\\|");
                if(f.length==8&&"ON".equals(f[1])&&"1".equals(f[3])){
                    int pid=Integer.parseInt(f[2]);if(pid<=0)throw new IOException("Invalid Bluetooth PID");
                    logs=root.run("/system/bin/logcat -b all -d --pid="+pid+" -v epoch bluetooth:I bluetooth-a2dp:I '*:S' | grep -E 'lhdcv5_encoder::lhdc_api|btif_a2dp_source_cleanup_codec_delayed:|bta_av_co.cc:.*SetActivePeer:' | tail -n 1200");
                    // Do not pair a log window with a connection that changed during collection.
                    String after=RootSession.result(root.run(broadcast(-1)));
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
        String[] f=s.split("\\|");if(f.length!=8||!"ON".equals(f[1])){clear(s.contains("ERROR")?s:"LHDCv5 is not active");return;}
        try{
            int pid=Integer.parseInt(f[2]),sel=Telemetry.selected(Long.parseLong(f[4],16)),rate=Integer.parseInt(f[5]),bits=Integer.parseInt(f[6]);boolean playing="1".equals(f[3]);
            String key=f[2]+"/"+f[5]+"/"+f[6]+"/"+f[7];
            if(!key.equals(session)){if(!session.isEmpty()){since=Math.max(since,lastPoll);sample=null;if(pending>=0){feedback.setText("Audio configuration changed; request not confirmed");pending=-1;}}session=key;}
            if(selected!=sel){if(selected>=0&&pending!=sel){since=Math.max(since,lastPoll);sample=null;}selected=sel;if(pending<0&&sel>=0)choices.setSelection(sel);}
            connection.setText(playing?"LHDCv5 • Playing":"LHDCv5 • Idle");
            mode.setText("Selected mode: "+(sel>=0?Telemetry.LABELS[sel]:"Unknown (0x"+f[4]+")"));
            format.setText(Telemetry.sampleRate(rate)+" kHz / "+Telemetry.bitDepth(bits)+" bit");
            if(!playing){sample=null;actual.setText("— kbps");detail.setText("Playback idle");}
            else{
                Telemetry.Sample x=Telemetry.latest(logs,pid,since,rate,bits);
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
            active=true;controls();
        }catch(Exception e){clear("Cannot decode Bluetooth status: "+e);}
    }
    private void clear(String msg){active=false;controls();connection.setText(msg);actual.setText("— kbps");mode.setText("Selected mode: —");format.setText("Audio format: —");detail.setText("No current encoder report");since=Math.max(since,lastPoll);session="";sample=null;if(pending>=0){feedback.setText("Request not confirmed: "+msg);pending=-1;}selected=-1;controls();}
    private void request(){
        if(!active||requesting||pending>=0)return;final int index=choices.getSelectedItemPosition();if(index<0||index>9)return;
        if(index==selected){feedback.setText("Already selected; encoder readout is independent.");return;}
        requesting=true;controls();ui.removeCallbacks(tick);feedback.setText("Sending "+Telemetry.LABELS[index]+"…");final long g=generation;
        worker.execute(()->{String msg;long start=System.currentTimeMillis();try{msg=RootSession.result(root.run(broadcast(index)));}catch(Exception e){msg="Error: "+e;}final String result=msg;
            ui.post(()->{requesting=false;if(!foreground)return;if(generation!=g){refresh();return;}if(result.equals("LHDCCTL|SENT")){pending=index;requestTime=start;since=start;sample=null;actual.setText("— kbps");detail.setText("Waiting for native encoder report");feedback.setText("Waiting for native encoder confirmation…");}else feedback.setText("Not applied: "+result);controls();refresh();});
        });
    }
}

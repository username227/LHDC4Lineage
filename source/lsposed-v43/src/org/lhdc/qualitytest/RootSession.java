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

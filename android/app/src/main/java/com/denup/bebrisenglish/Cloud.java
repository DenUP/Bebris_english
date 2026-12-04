package com.denup.bebrisenglish;

import android.media.MediaMetadataRetriever;
import android.os.SystemClock;
import java.net.*;
import java.io.*;

final class Cloud {
    static final String BASE="https://bebris-english-bridge.onrender.com";
    static final long LIMIT=128L*1024*1024;
    interface Progress { void report(String message); }
    private final android.net.Network network;
    Cloud(android.net.Network network){this.network=network;}
    private volatile boolean cancelled;
    private volatile HttpURLConnection connection;
    void cancel(){cancelled=true; HttpURLConnection c=connection; if(c!=null)c.disconnect();}
    void check() throws InterruptedIOException {
        if(cancelled||Thread.currentThread().isInterrupted())throw new InterruptedIOException("Отменено");
    }
    private HttpURLConnection open(String path,String token,int timeout) throws IOException {
        check();
        if(!token.matches("[A-Za-z0-9_-]{32,}"))throw new IOException("Настройте личный ключ облака");
        URL url=new URL(BASE+path);
        HttpURLConnection c=(HttpURLConnection)(network==null?url.openConnection():network.openConnection(url));
        c.setInstanceFollowRedirects(false);c.setConnectTimeout(timeout);c.setReadTimeout(timeout);
        c.setRequestProperty("Authorization","Bearer "+token);connection=c;check();return c;
    }
    private int status(String path,String token,int timeout) throws IOException {
        HttpURLConnection c=open(path,token,timeout);
        try{return c.getResponseCode();}finally{c.disconnect();connection=null;}
    }
    File fetch(Lesson l,boolean video,String token,File directory,Progress progress) throws Exception {
        String path=(video?"/video/":"/audio/")+l.id+(video?".mp4":".mp3");
        progress.report("Проверка соединения");
        if(status("/health",token,110000)!=200)throw new IOException("Нет доступа к облаку");
        long deadline=SystemClock.elapsedRealtime()+(video?1500000:420000);
        while(true){
            check();if(SystemClock.elapsedRealtime()>deadline)throw new IOException("Тайм-аут подготовки");
            int code=status("/prepare"+path,token,25000);
            if(code==200)break;
            if(code==502)throw new IOException("Источник урока недоступен");
            if(code!=202&&code!=503)throw new IOException("HTTP "+code);
            progress.report(code==503?"Сервер занят":"Сервер подготавливает "+(video?"видео":"аудио"));
            Thread.sleep(4000);
        }
        File tmp=File.createTempFile("lesson-",video?".mp4":".audio",directory);
        boolean success=false;
        try{
            HttpURLConnection c=open(path,token,90000);
            try {
                int code=c.getResponseCode();
                if(code!=200)throw new IOException("HTTP "+code);
                String mime=c.getContentType();
                if(mime==null||!(video?mime.startsWith("video/mp4"):(mime.startsWith("audio/mp4")||mime.startsWith("audio/mpeg"))))throw new IOException("Неподдерживаемый тип файла");
                long expected=c.getContentLengthLong(), total=0,last=0;
                if(expected>LIMIT)throw new IOException("Файл слишком большой");
                try(InputStream in=c.getInputStream();OutputStream out=new FileOutputStream(tmp)){
                    byte[] buffer=new byte[65536];int n;
                    while((n=in.read(buffer))!=-1){
                        check();total+=n;if(total>LIMIT)throw new IOException("Файл слишком большой");
                        out.write(buffer,0,n);
                        if(total-last>=262144){last=total;progress.report(expected>0?"Скачивание "+(total*100/expected)+"%":"Скачано "+(total/1048576)+" МБ");}
                    }
                }
                if(total==0||(expected>=0&&total!=expected))throw new IOException("Неполный файл");
            }finally{c.disconnect();connection=null;}
            check();progress.report("Проверка файла");validate(tmp,l,video,true);check();success=true;return tmp;
        }finally{if(!success)tmp.delete();}
    }
    static void validate(File file,Lesson l,boolean video,boolean checkDuration)throws Exception{
        MediaMetadataRetriever r=new MediaMetadataRetriever();
        try{
            r.setDataSource(file.getAbsolutePath());
            String duration=r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION);
            String track=r.extractMetadata(video?MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO:MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO);
            if(!"yes".equals(track)||duration==null||Long.parseLong(duration)<=0)throw new IOException("Медиафайл не читается");
            if(checkDuration&&Math.abs(Long.parseLong(duration)-l.seconds*1000L)>2000)throw new IOException("Длительность не совпадает с каталогом");
        }finally{r.release();}
    }
}

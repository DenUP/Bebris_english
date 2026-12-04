package com.denup.bebrisenglish;

import android.app.*;
import android.content.*;
import android.media.*;
import android.media.session.*;
import android.os.*;
import java.io.*;

public class PlaybackService extends Service {
    private static final String CHANNEL="playback";
    private final Handler handler=new Handler(Looper.getMainLooper());
    private final IBinder binder=new LocalBinder();
    private MediaPlayer player;
    private MediaSession session;
    private AudioManager manager;
    private AudioFocusRequest focus;
    private Lesson lesson;
    private boolean ready,foreground,resumeOnGain;
    private int pendingPosition, a=-1,b=-1;
    private boolean loop;
    private float speed=1f;
    private String error="";
    private final BroadcastReceiver noisy=new BroadcastReceiver(){public void onReceive(Context c,Intent i){pause();}};
    public class LocalBinder extends Binder { PlaybackService service(){return PlaybackService.this;} }
    private final Runnable tick=new Runnable(){public void run(){
        if(ready&&player!=null){
            if(loop&&a>=0&&b>a&&position()>=b)seek(a);
            save();
        }
        handler.postDelayed(this,1000);
    }};
    @Override public void onCreate(){
        super.onCreate();
        NotificationManager nm=getSystemService(NotificationManager.class);
        nm.createNotificationChannel(new NotificationChannel(CHANNEL,"Уроки английского",NotificationManager.IMPORTANCE_LOW));
        manager=getSystemService(AudioManager.class);
        AudioAttributes attrs=new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build();
        focus=new AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN).setAudioAttributes(attrs).setOnAudioFocusChangeListener(change->{
            if(change==AudioManager.AUDIOFOCUS_LOSS){resumeOnGain=false;pause();}
            else if(change==AudioManager.AUDIOFOCUS_LOSS_TRANSIENT||change==AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK){resumeOnGain=playing();pauseInternal();}
            else if(change==AudioManager.AUDIOFOCUS_GAIN&&resumeOnGain){resumeOnGain=false;play();}
        },handler).build();
        session=new MediaSession(this,"BebrisEnglish");
        session.setCallback(new MediaSession.Callback(){
            @Override public void onPlay(){play();}
            @Override public void onPause(){pause();}
            @Override public void onSeekTo(long pos){seek((int)pos);}
            @Override public void onFastForward(){seek(position()+10000);}
            @Override public void onRewind(){seek(position()-10000);}
            @Override public void onStop(){stopPlayback();}
        });
        session.setActive(true);
        IntentFilter filter=new IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY);
        if(Build.VERSION.SDK_INT>=33)registerReceiver(noisy,filter,Context.RECEIVER_NOT_EXPORTED);else registerReceiver(noisy,filter);
        handler.post(tick);
    }
    @Override public IBinder onBind(Intent intent){return binder;}
    @Override public int onStartCommand(Intent intent,int flags,int startId){
        if(intent!=null&&"toggle".equals(intent.getAction()))toggle();
        if(intent!=null&&"stop".equals(intent.getAction()))stopPlayback();
        if(intent!=null&&"back".equals(intent.getAction()))seek(position()-10000);
        if(intent!=null&&"forward".equals(intent.getAction()))seek(position()+10000);
        return START_NOT_STICKY;
    }
    Lesson current(){return lesson;}
    boolean ready(){return ready;}
    boolean playing(){return ready&&player!=null&&player.isPlaying();}
    int position(){return ready&&player!=null?player.getCurrentPosition():pendingPosition;}
    int duration(){return ready&&player!=null?player.getDuration():lesson==null?0:lesson.seconds*1000;}
    float speed(){return speed;}
    int pointA(){return a;}
    int pointB(){return b;}
    boolean looping(){return loop;}
    String error(){return error;}
    void select(Lesson l){
        if(lesson!=null&&lesson.id.equals(l.id)&&ready)return;
        pause();save();releasePlayer();lesson=l;ready=false;error="";a=b=-1;loop=false;
        pendingPosition=getSharedPreferences("progress",MODE_PRIVATE).getInt("pos."+l.id,0);
        getSharedPreferences("progress",MODE_PRIVATE).edit().putString("selected",l.id).apply();
        File file=Lesson.audio(this,l.id);
        if(!file.isFile()){publish();return;}
        try{
            MediaPlayer m=new MediaPlayer();player=m;
            m.setAudioAttributes(new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build());
            m.setWakeMode(this,PowerManager.PARTIAL_WAKE_LOCK);
            m.setDataSource(file.getAbsolutePath());
            m.setOnPreparedListener(p->{if(player!=p)return;ready=true;seek(pendingPosition);publish();});
            m.setOnSeekCompleteListener(p->{if(player==p){pendingPosition=p.getCurrentPosition();save();publish();}});
            m.setOnCompletionListener(p->{if(player!=p)return;pause();seek(0);});
            m.setOnErrorListener((p,what,extra)->{if(player==p){ready=false;error="Ошибка воспроизведения";publish();}return true;});
            m.prepareAsync();
        }catch(Exception e){releasePlayer();error="Не удалось открыть аудио";publish();}
    }
    void reload(){if(lesson!=null){Lesson l=lesson;releasePlayer();lesson=null;select(l);}}
    void toggle(){if(playing())pause();else play();}
    void play(){
        if(!ready||player==null)return;
        try{
            startService(new Intent(this,PlaybackService.class));
            foreground=true;startForeground(11,notification());
            if(manager.requestAudioFocus(focus)!=AudioManager.AUDIOFOCUS_REQUEST_GRANTED){stopForeground(STOP_FOREGROUND_REMOVE);foreground=false;stopSelf();return;}
            player.start();player.setPlaybackParams(player.getPlaybackParams().setSpeed(speed));publish();
        }catch(Exception e){error="Не удалось начать воспроизведение";pause();}
    }
    private void pauseInternal(){if(playing())player.pause();save();publish();}
    void pause(){resumeOnGain=false;pauseInternal();if(manager!=null&&focus!=null)manager.abandonAudioFocusRequest(focus);}
    void stopPlayback(){pause();stopForeground(STOP_FOREGROUND_REMOVE);foreground=false;stopSelf();}
    void seek(int ms){pendingPosition=Math.max(0,Math.min(ms,duration()));if(ready&&player!=null)player.seekTo(pendingPosition,MediaPlayer.SEEK_CLOSEST);if(lesson!=null)getSharedPreferences("progress",MODE_PRIVATE).edit().putInt("pos."+lesson.id,pendingPosition).apply();publish();}
    void speed(float value){speed=value;if(playing())player.setPlaybackParams(player.getPlaybackParams().setSpeed(value));publish();}
    void markA(){a=position();if(b<=a){b=-1;loop=false;}}
    void markB(){if(a>=0&&position()>a)b=position();}
    void toggleLoop(){if(a>=0&&b>a)loop=!loop;}
    void save(){if(lesson!=null)getSharedPreferences("progress",MODE_PRIVATE).edit().putInt("pos."+lesson.id,position()).apply();}
    private void releasePlayer(){ready=false;if(player!=null){player.release();player=null;}}
    private PendingIntent action(String action,int request){return PendingIntent.getService(this,request,new Intent(this,PlaybackService.class).setAction(action),PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_UPDATE_CURRENT);}
    private Notification notification(){
        PendingIntent open=PendingIntent.getActivity(this,0,new Intent(this,MainActivity.class),PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_UPDATE_CURRENT);
        return new Notification.Builder(this,CHANNEL).setSmallIcon(android.R.drawable.ic_media_play).setContentTitle(lesson==null?"Bebris English":"Урок №"+lesson.index)
            .setContentText(lesson==null?"":lesson.title).setContentIntent(open).setOnlyAlertOnce(true).setOngoing(playing())
            .addAction(new Notification.Action.Builder(android.R.drawable.ic_media_rew,"−10",action("back",1)).build())
            .addAction(new Notification.Action.Builder(playing()?android.R.drawable.ic_media_pause:android.R.drawable.ic_media_play,playing()?"Пауза":"Играть",action("toggle",2)).build())
            .addAction(new Notification.Action.Builder(android.R.drawable.ic_media_ff,"+10",action("forward",3)).build())
            .addAction(new Notification.Action.Builder(android.R.drawable.ic_menu_close_clear_cancel,"Стоп",action("stop",4)).build())
            .setStyle(new Notification.MediaStyle().setMediaSession(session.getSessionToken()).setShowActionsInCompactView(0,1,2)).build();
    }
    private void publish(){
        if(session==null)return;
        if(lesson!=null)session.setMetadata(new MediaMetadata.Builder().putString(MediaMetadata.METADATA_KEY_TITLE,lesson.title).putLong(MediaMetadata.METADATA_KEY_DURATION,duration()).build());
        session.setPlaybackState(new PlaybackState.Builder().setActions(PlaybackState.ACTION_PLAY|PlaybackState.ACTION_PAUSE|PlaybackState.ACTION_PLAY_PAUSE|PlaybackState.ACTION_SEEK_TO|PlaybackState.ACTION_FAST_FORWARD|PlaybackState.ACTION_REWIND|PlaybackState.ACTION_STOP)
            .setState(playing()?PlaybackState.STATE_PLAYING:PlaybackState.STATE_PAUSED,position(),playing()?speed:0).build());
        if(foreground)getSystemService(NotificationManager.class).notify(11,notification());
    }
    @Override public void onDestroy(){handler.removeCallbacksAndMessages(null);pause();save();releasePlayer();unregisterReceiver(noisy);session.release();super.onDestroy();}
}

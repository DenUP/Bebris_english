package com.denup.bebrisenglish;

import android.Manifest;
import android.app.*;
import android.content.*;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.media.MediaPlayer;
import android.net.*;
import android.os.*;
import android.text.*;
import android.view.*;
import android.widget.*;
import java.io.*;
import java.nio.file.*;
import java.util.*;
import java.util.concurrent.*;

public class MainActivity extends Activity {
    private static final int ORANGE=0xffff982f, BG=0xff101010, CARD=0xff222222, MUTED=0xffaaaaaa;
    private static final int IMPORT=40;
    private final Handler ui=new Handler(Looper.getMainLooper());
    private final ExecutorService worker=Executors.newSingleThreadExecutor();
    private List<Lesson> lessons;
    private Set<String> cloudIds=Collections.emptySet();
    private Lesson selected;
    private PlaybackService playback;
    private boolean bound, visible, seeking, wantsVideo;
    private int generation;
    private Cloud cloud;
    private Future<?> job;
    private String progress="";
    private SharedPreferences settings;
    private LinearLayout root,card;
    private TextView title,details,offline,status,clock,loopInfo;
    private Button play,videoButton,cancel,speed,loopButton,importButton;
    private SeekBar seek;
    private VideoView video;
    private MediaPlayer picture;
    private String pictureId="";
    private boolean pictureReady;
    private final ServiceConnection binding=new ServiceConnection(){
        public void onServiceConnected(ComponentName n,IBinder b){
            playback=((PlaybackService.LocalBinder)b).service();
            Lesson current=playback.current();
            if(current!=null&&!current.id.equals(selected.id))selected=current;
            else playback.select(selected);
            render();maybeDownload();
        }
        public void onServiceDisconnected(ComponentName n){playback=null;render();}
    };
    private final Runnable tick=new Runnable(){public void run(){if(visible){refresh();ui.postDelayed(this,350);}}};
    @Override public void onCreate(Bundle state){
        super.onCreate(state);getWindow().setStatusBarColor(BG);getWindow().setNavigationBarColor(BG);
        settings=getSharedPreferences("settings",MODE_PRIVATE);
        settings.edit().remove("token").apply();
        try{lessons=Lesson.load(this);cloudIds=Lesson.cloudIds(this);}catch(Exception e){new AlertDialog.Builder(this).setMessage("Каталог не читается").setPositiveButton("Закрыть",(d,w)->finish()).show();return;}
        String id=getSharedPreferences("progress",MODE_PRIVATE).getString("selected","Hp9wUEDasY4");
        selected=lessons.get(0);for(Lesson l:lessons)if(l.id.equals(id)){selected=l;break;}
        createUI();render();
        if(Build.VERSION.SDK_INT>=33&&checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED)
            requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS},41);
    }
    private int dp(float v){return Math.round(v*getResources().getDisplayMetrics().density);}
    private GradientDrawable rounded(int color,int radius){GradientDrawable d=new GradientDrawable();d.setColor(color);d.setCornerRadius(dp(radius));return d;}
    private TextView label(String text,int size,int color){
        TextView v=new TextView(this);v.setText(text);v.setTextSize(size);v.setTextColor(color);v.setPadding(0,dp(5),0,dp(5));return v;
    }
    private Button button(String text,Runnable run){
        Button b=new Button(this);b.setText(text);b.setAllCaps(false);b.setTextColor(ORANGE);b.setTextSize(15);
        b.setBackgroundTintList(android.content.res.ColorStateList.valueOf(0xff44301e));
        b.setOnClickListener(v->run.run());return b;
    }
    private LinearLayout horizontal(){LinearLayout r=new LinearLayout(this);r.setGravity(Gravity.CENTER_VERTICAL);return r;}
    private void weight(LinearLayout row,View v){row.addView(v,new LinearLayout.LayoutParams(0,-2,1));}
    private void createUI(){
        root=new LinearLayout(this);root.setOrientation(LinearLayout.VERTICAL);root.setBackgroundColor(BG);root.setPadding(dp(16),dp(10),dp(16),dp(12));
        root.setOnApplyWindowInsetsListener((v,insets)->{
            if(Build.VERSION.SDK_INT>=30){android.graphics.Insets s=insets.getInsets(WindowInsets.Type.systemBars());v.setPadding(dp(16)+s.left,dp(10)+s.top,dp(16)+s.right,dp(12)+s.bottom);}
            else v.setPadding(dp(16),dp(10),dp(16),dp(12));return insets;
        });
        setContentView(root);root.requestApplyInsets();
        LinearLayout bar=horizontal();TextView brand=label("Bebris English",21,Color.WHITE);brand.setTypeface(null,Typeface.BOLD);weight(bar,brand);bar.addView(button("Все видео",this::catalog));root.addView(bar);
        ScrollView scroll=new ScrollView(this);root.addView(scroll,new LinearLayout.LayoutParams(-1,0,1));
        LinearLayout content=new LinearLayout(this);content.setOrientation(LinearLayout.VERTICAL);scroll.addView(content);
        card=new LinearLayout(this);card.setOrientation(LinearLayout.VERTICAL);card.setPadding(dp(18),dp(18),dp(18),dp(18));card.setBackground(rounded(CARD,24));content.addView(card);
        card.addView(label("Текущий урок",16,MUTED));
        title=label("",22,Color.WHITE);title.setTypeface(null,Typeface.BOLD);card.addView(title);
        details=label("",14,MUTED);card.addView(details);
        offline=label("",16,0xff55cf77);card.addView(offline);
        videoButton=button("Видео",this::toggleVideo);card.addView(videoButton);
        video=new VideoView(this);video.setAudioFocusRequest(android.media.AudioManager.AUDIOFOCUS_NONE);video.setVisibility(View.GONE);card.addView(video,new LinearLayout.LayoutParams(-1,dp(195)));
        video.setOnPreparedListener(p->{picture=p;pictureReady=true;p.setVolume(0,0);refreshPicture();});
        video.setOnErrorListener((p,w,e)->{hidePicture();progress="Ошибка открытия видео";render();return true;});
        seek=new SeekBar(this);seek.setProgressTintList(android.content.res.ColorStateList.valueOf(ORANGE));card.addView(seek);
        seek.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener(){
            public void onStartTrackingTouch(SeekBar s){seeking=true;}
            public void onStopTrackingTouch(SeekBar s){seeking=false;if(playback!=null)playback.seek(s.getProgress());refresh();}
            public void onProgressChanged(SeekBar s,int value,boolean user){if(user)clock.setText(Lesson.time(value)+" / "+Lesson.time(s.getMax()));}
        });
        clock=label("",14,MUTED);card.addView(clock);
        LinearLayout controls=horizontal();weight(controls,button("↶ 10",()->{if(playback!=null)playback.seek(playback.position()-10000);}));
        play=button("▶",()->{if(playback!=null)playback.toggle();refresh();});play.setTextSize(24);weight(controls,play);
        weight(controls,button("10 ↷",()->{if(playback!=null)playback.seek(playback.position()+10000);}));card.addView(controls);
        LinearLayout extra=horizontal();
        speed=button("1.00×",this::speedDialog);weight(extra,speed);weight(extra,button("A",()->{if(playback!=null)playback.markA();refresh();}));
        weight(extra,button("B",()->{if(playback!=null)playback.markB();refresh();}));loopButton=button("↻",()->{if(playback!=null)playback.toggleLoop();refresh();});weight(extra,loopButton);card.addView(extra);
        loopInfo=label("",13,MUTED);card.addView(loopInfo);
        status=label("",14,MUTED);content.addView(status);
        cancel=button("Отменить загрузку",()->{cancelJob();progress="Загрузка отменена";render();});content.addView(cancel);
        content.addView(button("Настройки автозагрузки",this::settingsDialog));
        content.addView(button("Скачать / повторить аудио",()->{if(!Lesson.audio(this,selected.id).isFile())download(false);}));
        importButton=button("Импорт аудио из файлов",()->{
            Intent i=new Intent(Intent.ACTION_OPEN_DOCUMENT).setType("audio/*").addCategory(Intent.CATEGORY_OPENABLE);
            startActivityForResult(i,IMPORT);
        });content.addView(importButton);
        content.addView(button("Удалить только видео",()->{if(job!=null)return;hidePicture();Lesson.video(this,selected.id).delete();render();}));
    }
    @Override protected void onStart(){
        super.onStart();if(selected==null)return;visible=true;
        bound=bindService(new Intent(this,PlaybackService.class),binding,BIND_AUTO_CREATE);
        ui.removeCallbacks(tick);ui.post(tick);
    }
    @Override protected void onStop(){
        visible=false;ui.removeCallbacks(tick);hidePicture();
        if(playback!=null)playback.save();
        if(bound){unbindService(binding);bound=false;}playback=null;
        cancelJob();super.onStop();
    }
    @Override protected void onDestroy(){cancelJob();worker.shutdownNow();ui.removeCallbacksAndMessages(null);super.onDestroy();}
    private void render(){
        if(title==null||selected==null)return;
        title.setText(selected.title);details.setText("Видео "+selected.index+" из "+lessons.size()+" · "+Lesson.time(selected.seconds*1000)+"\nОранжевый плейлист");
        boolean audio=Lesson.audio(this,selected.id).isFile(),clip=Lesson.video(this,selected.id).isFile();
        offline.setText(audio?"✓ Доступен без интернета":job!=null?"Подготовка аудио…":cloudIds.contains(selected.id)?"Доступен для загрузки":"Пока нет облачного источника");offline.setTextColor(audio?0xff55cf77:MUTED);
        videoButton.setText(pictureId.isEmpty()?(clip?"Видео":"Скачать видео"):"Аудио");
        videoButton.setEnabled(audio&&(clip||(job==null&&cloudIds.contains(selected.id))));
        status.setText(progress);cancel.setVisibility(job==null?View.GONE:View.VISIBLE);importButton.setEnabled(job==null);
        refresh();
    }
    private void refresh(){
        if(play==null)return;
        boolean ready=playback!=null&&playback.ready();
        play.setEnabled(ready);seek.setEnabled(ready);play.setText(ready&&playback.playing()?"Ⅱ":"▶");
        if(!seeking){int end=ready?playback.duration():selected.seconds*1000;int pos=ready?playback.position():0;seek.setMax(Math.max(1,end));seek.setProgress(pos);clock.setText(Lesson.time(pos)+" / "+Lesson.time(end));}
        if(playback!=null){
            speed.setText(String.format(Locale.ROOT,"%.2f×",playback.speed()));
            loopButton.setText(playback.looping()?"↻ ✓":"↻");
            loopInfo.setText(playback.pointA()<0?"":("A "+Lesson.time(playback.pointA())+" · B "+(playback.pointB()<0?"—":Lesson.time(playback.pointB()))));
        }
        refreshPicture();
    }
    private void choose(Lesson l){
        if(selected.id.equals(l.id))return;
        cancelJob();hidePicture();selected=l;progress="";
        if(playback!=null)playback.select(l);
        else getSharedPreferences("progress",MODE_PRIVATE).edit().putString("selected",l.id).apply();
        render();maybeDownload();
    }
    private void catalog(){
        LinearLayout layout=new LinearLayout(this);layout.setOrientation(LinearLayout.VERTICAL);layout.setPadding(dp(12),0,dp(12),0);
        EditText search=new EditText(this);search.setSingleLine(true);search.setHint("Название или позиция видео");layout.addView(search);
        CheckBox available=new CheckBox(this);available.setText("Доступные для загрузки и офлайн");available.setChecked(true);layout.addView(available);
        layout.addView(label("В облачном каталоге: "+cloudIds.size()+" из "+lessons.size(),13,MUTED));
        CheckBox local=new CheckBox(this);local.setText("Только скачанные");layout.addView(local);
        ListView list=new ListView(this);layout.addView(list,new LinearLayout.LayoutParams(-1,dp(420)));
        ArrayList<Lesson> shown=new ArrayList<>();ArrayList<String> labels=new ArrayList<>();
        ArrayAdapter<String> adapter=new ArrayAdapter<>(this,android.R.layout.simple_list_item_1,labels);list.setAdapter(adapter);
        Runnable filter=()->{
            String query=search.getText().toString().trim().toLowerCase(Locale.ROOT);
            shown.clear();labels.clear();int current=-1;
            for(Lesson l:lessons){
                boolean ready=Lesson.audio(this,l.id).isFile();
                if(local.isChecked()&&!ready)continue;
                if(available.isChecked()&&!ready&&!cloudIds.contains(l.id))continue;
                if(!query.isEmpty()&&!l.title.toLowerCase(Locale.ROOT).contains(query)&&!String.valueOf(l.index).equals(query))continue;
                if(l.id.equals(selected.id))current=shown.size();
                shown.add(l);labels.add((l.id.equals(selected.id)?"✓ ":"")+"№"+l.index+" · "+Lesson.time(l.seconds*1000)+"\n"+l.title+"\n"+(ready?"Офлайн":cloudIds.contains(l.id)?"Доступен для загрузки":"Нет облачного источника"));
            }
            adapter.notifyDataSetChanged();if(query.isEmpty()&&current>=0)list.setSelection(current);
        };
        search.addTextChangedListener(new TextWatcher(){public void beforeTextChanged(CharSequence s,int st,int c,int a){}public void onTextChanged(CharSequence s,int st,int b,int c){filter.run();}public void afterTextChanged(Editable e){}});
        local.setOnCheckedChangeListener((b,c)->filter.run());
        available.setOnCheckedChangeListener((b,c)->filter.run());
        AlertDialog dialog=new AlertDialog.Builder(this).setTitle("Все видео").setView(layout).setNegativeButton("Закрыть",null).create();
        list.setOnItemClickListener((p,v,pos,id)->{Lesson l=shown.get(pos);dialog.dismiss();choose(l);});filter.run();dialog.show();
    }
    private void settingsDialog(){
        LinearLayout layout=new LinearLayout(this);layout.setOrientation(LinearLayout.VERTICAL);layout.setPadding(dp(20),0,dp(20),0);
        layout.addView(label("Облако подключается автоматически. Регистрация не требуется.",15,Color.WHITE));
        CheckBox audio=new CheckBox(this);audio.setText("Автозагрузка аудио");audio.setChecked(settings.getBoolean("autoAudio",true));layout.addView(audio);
        CheckBox clip=new CheckBox(this);clip.setText("Автозагрузка видео по Wi-Fi");clip.setChecked(settings.getBoolean("autoVideo",false));layout.addView(clip);
        new AlertDialog.Builder(this).setTitle("Настройки автозагрузки").setView(layout).setNegativeButton("Отмена",null)
            .setPositiveButton("Сохранить",(d,w)->{
                cancelJob();settings.edit().putBoolean("autoAudio",audio.isChecked()).putBoolean("autoVideo",clip.isChecked()).apply();
                progress="Настройки сохранены";render();maybeDownload();
            }).show();
    }
    private void speedDialog(){
        String[] names={"0.75×","1.00×","1.25×","1.50×"};float[] values={.75f,1f,1.25f,1.5f};
        new AlertDialog.Builder(this).setTitle("Скорость").setItems(names,(d,w)->{if(playback!=null)playback.speed(values[w]);refresh();}).show();
    }
    private Network wifiNetwork(){
        ConnectivityManager c=getSystemService(ConnectivityManager.class);
        Network network=c.getActiveNetwork();
        if(network==null)return null;
        NetworkCapabilities cap=c.getNetworkCapabilities(network);
        return cap!=null&&cap.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)?network:null;
    }
    private boolean wifi(){return wifiNetwork()!=null;}
    private void maybeDownload(){
        if(!visible||job!=null||!cloudIds.contains(selected.id))return;
        if(!Lesson.audio(this,selected.id).isFile()&&settings.getBoolean("autoAudio",true))download(false);
        else if(Lesson.audio(this,selected.id).isFile()&&!Lesson.video(this,selected.id).isFile()&&settings.getBoolean("autoVideo",false)&&wifi())download(true);
    }
    private void cancelJob(){
        generation++;if(cloud!=null){cloud.cancel();cloud=null;}if(job!=null){job.cancel(true);job=null;}wantsVideo=false;
    }
    private void download(boolean clip){
        if(job!=null)return;
        if(!cloudIds.contains(selected.id)){wantsVideo=false;progress="Для этого урока пока нет облачного источника. Выберите доступный урок или импортируйте аудио.";render();return;}
        Network network=clip?wifiNetwork():null;
        if(clip&&network==null){progress="Видео скачивается по Wi-Fi";render();return;}
        final Lesson lesson=selected;final int gen=++generation;final Cloud task=new Cloud(network);cloud=task;
        progress="Начало загрузки";job=worker.submit(()->{
            try{
                File tmp=task.fetch(lesson,clip,getFilesDir(),message->ui.post(()->{if(gen==generation){progress=message;render();}}));
                ui.post(()->finishFile(gen,lesson,tmp,clip,false));
            }catch(Exception e){ui.post(()->failure(gen,e));}
        });render();
    }
    private void finishFile(int gen,Lesson lesson,File tmp,boolean clip,boolean replace){
        if(gen!=generation||!selected.id.equals(lesson.id)||isDestroyed()){tmp.delete();return;}
        cloud=null;job=null;
        try{
            File destination=clip?Lesson.video(this,lesson.id):Lesson.audio(this,lesson.id);
            Files.move(tmp.toPath(),destination.toPath(),StandardCopyOption.ATOMIC_MOVE,StandardCopyOption.REPLACE_EXISTING);
            if(!clip&&replace){
                hidePicture();Lesson.video(this,lesson.id).delete();
                if(playback!=null)playback.seek(0);
                getSharedPreferences("progress",MODE_PRIVATE).edit().putInt("pos."+lesson.id,0).apply();
            }
            if(!clip&&playback!=null)playback.reload();
            progress=clip?"Видео сохранено":"Аудио сохранено";
            if(clip&&wantsVideo){wantsVideo=false;showPicture();}
            render();if(!clip)maybeDownload();
        }catch(Exception e){tmp.delete();failure(gen,e);}
    }
    private void failure(int gen,Exception e){
        if(gen!=generation||isDestroyed())return;cloud=null;job=null;wantsVideo=false;
        // Don't expose request URLs or credentials in the UI.
        progress=e instanceof IOException&&e.getMessage()!=null&&!e.getMessage().contains("https")?"Ошибка: "+e.getMessage():"Не удалось получить или открыть файл";
        render();
    }
    private void toggleVideo(){
        if(!pictureId.isEmpty()){hidePicture();render();return;}
        if(Lesson.video(this,selected.id).isFile()){showPicture();render();return;}
        wantsVideo=true;download(true);
    }
    private void showPicture(){
        File file=Lesson.video(this,selected.id);if(!file.isFile())return;
        pictureId=selected.id;pictureReady=false;video.setVisibility(View.VISIBLE);video.setVideoPath(file.getAbsolutePath());video.requestFocus();
    }
    private void hidePicture(){
        if(video!=null){pictureReady=false;picture=null;pictureId="";video.stopPlayback();video.setVisibility(View.GONE);}
    }
    private void refreshPicture(){
        if(!visible||!pictureReady||picture==null||playback==null||!playback.ready())return;
        try{
            int pos=playback.position();
            if(Math.abs(video.getCurrentPosition()-pos)>800)video.seekTo(pos);
            if(playback.playing()){
                if(!video.isPlaying())video.start();
                if(Math.abs(picture.getPlaybackParams().getSpeed()-playback.speed())>.01f)picture.setPlaybackParams(picture.getPlaybackParams().setSpeed(playback.speed()));
            }else if(video.isPlaying())video.pause();
        }catch(IllegalStateException ignored){}
    }
    @Override protected void onActivityResult(int request,int result,Intent data){
        super.onActivityResult(request,result,data);
        if(request!=IMPORT||result!=RESULT_OK||data==null||data.getData()==null||job!=null)return;
        Uri uri=data.getData();Lesson lesson=selected;int gen=++generation;
        Runnable start=()->{progress="Импорт аудио";job=worker.submit(()->{
            File tmp=null;
            try{
                tmp=File.createTempFile("import-",".audio",getFilesDir());
                try(InputStream in=getContentResolver().openInputStream(uri);OutputStream out=new FileOutputStream(tmp)){
                    if(in==null)throw new IOException("Файл недоступен");byte[] buffer=new byte[65536];int n;long size=0;
                    while((n=in.read(buffer))!=-1){if(Thread.currentThread().isInterrupted())throw new InterruptedIOException();size+=n;if(size>Cloud.LIMIT)throw new IOException("Файл слишком большой");out.write(buffer,0,n);}
                }
                Cloud.validate(tmp,lesson,false,false);File ready=tmp;tmp=null;ui.post(()->finishFile(gen,lesson,ready,false,true));
            }catch(Exception e){if(tmp!=null)tmp.delete();ui.post(()->failure(gen,e));}
        });render();};
        if(Lesson.audio(this,lesson.id).isFile())new AlertDialog.Builder(this).setMessage("Заменить аудио? Позиция и старое видео будут сброшены.").setNegativeButton("Отмена",null).setPositiveButton("Заменить",(d,w)->start.run()).show();else start.run();
    }
}

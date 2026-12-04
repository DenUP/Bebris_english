package com.denup.bebrisenglish;

import android.content.Context;
import org.json.*;
import java.util.*;
import java.io.*;

final class Lesson {
    final String id, title;
    final int index, seconds;
    Lesson(JSONObject item) throws JSONException {
        id=item.getString("videoID"); title=item.getString("title");
        index=item.getInt("index"); seconds=item.getInt("seconds");
        if (!id.matches("[A-Za-z0-9_-]{11}")) throw new JSONException("Invalid ID");
    }
    static List<Lesson> load(Context context) throws Exception {
        try (InputStream input=context.getAssets().open("catalog.json")) {
            ByteArrayOutputStream data=new ByteArrayOutputStream();
            byte[] buffer=new byte[16384]; int n;
            while((n=input.read(buffer))!=-1) data.write(buffer,0,n);
            JSONArray array=new JSONArray(data.toString("UTF-8"));
            List<Lesson> result=new ArrayList<>(); Set<String> ids=new HashSet<>();
            for(int i=0;i<array.length();i++) {
                Lesson lesson=new Lesson(array.getJSONObject(i));
                if(lesson.index!=i+1 || !ids.add(lesson.id)) throw new IOException("Invalid catalog");
                result.add(lesson);
            }
            if(result.size()!=1033) throw new IOException("Incomplete catalog");
            return result;
        }
    }
    static Set<String> cloudIds(Context context) throws Exception {
        try (InputStream input=context.getAssets().open("boosty_catalog.json")) {
            ByteArrayOutputStream data=new ByteArrayOutputStream();
            byte[] buffer=new byte[16384]; int n;
            while((n=input.read(buffer))!=-1) data.write(buffer,0,n);
            JSONArray array=new JSONArray(data.toString("UTF-8"));
            Set<String> ids=new HashSet<>();
            for(int i=0;i<array.length();i++){
                String id=array.getJSONObject(i).getString("videoID");
                if(!id.matches("[A-Za-z0-9_-]{11}")||!ids.add(id))throw new IOException("Invalid cloud catalog");
            }
            return ids;
        }
    }
    static File audio(Context c,String id){return new File(c.getFilesDir(),id+".audio");}
    static File video(Context c,String id){return new File(c.getFilesDir(),id+".video.mp4");}
    static String time(int ms){int s=Math.max(0,ms/1000);return String.format(Locale.ROOT,"%d:%02d",s/60,s%60);}
}

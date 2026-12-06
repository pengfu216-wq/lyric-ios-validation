package app.lyricdesk.mobile;

import android.app.Activity;
import android.media.AudioAttributes;
import android.media.MediaPlayer;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.graphics.Bitmap;
import android.graphics.Typeface;
import android.util.LruCache;
import android.view.*;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputMethodManager;
import android.widget.*;
import android.webkit.CookieManager;
import org.json.*;
import java.io.*;
import java.util.concurrent.*;

public final class MainActivity extends Activity {
    private final Handler ui=new Handler(Looper.getMainLooper());
    private final ExecutorService requests=Executors.newFixedThreadPool(3);
    private final ExecutorService artwork=Executors.newFixedThreadPool(4);
    private final LruCache<String,Bitmap> covers=new LruCache<>(36);
    private LinearLayout page;
    private TextView status;
    private ImageView qr;
    private EditText query;
    private ListView results;
    private int generation;
    private boolean searching;
    private boolean saving;

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        CookieManager.getInstance().setAcceptCookie(true);
        login();
    }
    private int dp(int n) {return Math.round(n*getResources().getDisplayMetrics().density);}
    private TextView text(String value,int size) {
        TextView t=new TextView(this); t.setTextSize(size); t.setText(value); return t;
    }
    private Button button(String name,Runnable action) {
        Button b=new Button(this); b.setText(name); b.setAllCaps(false);
        b.setOnClickListener(v->action.run()); return b;
    }
    private void page(String title) {
        generation++;
        page=new LinearLayout(this); page.setOrientation(LinearLayout.VERTICAL);
        page.setPadding(dp(16),dp(12),dp(16),dp(8));
        page.setOnApplyWindowInsetsListener((v,insets)->{
            v.setPadding(dp(16)+insets.getSystemWindowInsetLeft(),dp(12)+insets.getSystemWindowInsetTop(),
                    dp(16)+insets.getSystemWindowInsetRight(),dp(8)+insets.getSystemWindowInsetBottom());
            return insets;
        });
        getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_LAYOUT_STABLE|View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN|View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR);
        setContentView(page);
        TextView heading=text(title,28); heading.setTypeface(Typeface.DEFAULT,Typeface.BOLD);
        page.addView(heading);
        status=text("",15);
    }
    private boolean active(int token) {return token==generation && !isFinishing() && !isDestroyed();}
    private String reason(Exception e) {
        return e.getLocalizedMessage()==null?"请求失败，请重试":e.getLocalizedMessage();
    }
    private boolean loggedIn() {
        String cookie=CookieManager.getInstance().getCookie(Net.SITE);
        return cookie!=null && java.util.regex.Pattern.compile("(?:^|;\\s*)MUSIC_U=[^;]+").matcher(cookie).find();
    }
    private void login() {
        searching=false; page("网易云歌词");
        LinearLayout center=new LinearLayout(this); center.setOrientation(LinearLayout.VERTICAL);
        center.setGravity(Gravity.CENTER); page.addView(center,new LinearLayout.LayoutParams(-1,0,1));
        center.addView(text("扫码登录",24));
        qr=new ImageView(this); center.addView(qr,dp(208),dp(208));
        center.addView(status); Button refresh=button("刷新二维码",this::login); center.addView(refresh);
        center.addView(button("进入歌曲搜索",this::searchPage));
        if(loggedIn()) {
            status.setText("已登录网易云音乐"); qr.setVisibility(View.GONE); refresh.setVisibility(View.GONE); return;
        }
        int token=generation; status.setText("正在获取二维码…");
        requests.execute(()->{
            try {
                String key=Net.api("/api/login/qrcode/unikey","type","1","timestamp",""+System.currentTimeMillis()).getString("unikey");
                Bitmap image=Net.qr(key);
                ui.post(()->{if(active(token)){
                    qr.setImageBitmap(image); qr.setContentDescription("网易云登录二维码"); status.setText("请使用网易云音乐 App 扫码"); poll(token,key);
                }});
            } catch(Exception e){error(token,e);}
        });
    }
    private void error(int token, Exception e) {ui.post(()->{if(active(token))status.setText(reason(e));});}
    private void poll(int token,String key) {
        ui.postDelayed(()->{
            if(!active(token))return;
            requests.execute(()->{
                try {
                    int code=Net.api("/api/login/qrcode/client/login","type","1","key",key,"timestamp",""+System.currentTimeMillis()).optInt("code");
                    ui.post(()->{
                        if(!active(token))return;
                        if(code==801 || code==802){
                            if(code==802)status.setText("已扫码，请在网易云音乐中确认");
                            poll(token,key);
                        } else if(code==803 && loggedIn()) searchPage();
                        else {qr.setImageDrawable(null); qr.setContentDescription(null); status.setText("二维码已失效，请刷新");}
                    });
                } catch(Exception e){error(token,e);}
            });
        },2000);
    }
    private void searchPage() {
        searching=true; page("歌曲搜索");
        LinearLayout line=new LinearLayout(this);
        query=new EditText(this); query.setSingleLine(); query.setHint("输入歌名或歌手");
        query.setImeOptions(EditorInfo.IME_ACTION_SEARCH);
        query.setOnEditorActionListener((v,action,event)->{if(action==EditorInfo.IME_ACTION_SEARCH){search();return true;} return false;});
        line.addView(query,new LinearLayout.LayoutParams(0,-2,1));
        line.addView(button("搜索",this::search)); page.addView(line); page.addView(status);
        results=new ListView(this); page.addView(results,new LinearLayout.LayoutParams(-1,0,1));
    }
    private void search() {
        String term=query.getText().toString().trim(); int token=++generation;
        ((InputMethodManager)getSystemService(INPUT_METHOD_SERVICE)).hideSoftInputFromWindow(query.getWindowToken(),0);
        results.setAdapter(null); status.setText(term.isEmpty()?"请输入歌名或歌手":"正在搜索…");
        if(term.isEmpty())return;
        requests.execute(()->{
            try {
                JSONObject r=Net.api("/api/cloudsearch/pc","s",term,"type","1","limit","50","offset","0");
                if(r.optInt("code")!=200)throw new IOException("搜索失败，请重试");
                JSONObject result=r.optJSONObject("result");
                JSONArray songs=result==null?null:result.optJSONArray("songs");
                ui.post(()->{if(active(token)){
                    status.setText(songs==null || songs.length()==0?"没有找到歌曲":"搜索结果");
                    if(songs!=null)results.setAdapter(new Songs(songs));
                }});
            } catch(Exception e){error(token,e);}
        });
    }
    private final class Row extends LinearLayout {
        final Button preview; final ImageView cover; final TextView title,artist;
        JSONObject song;
        Row(){
            super(MainActivity.this); setGravity(Gravity.CENTER_VERTICAL);
            setPadding(0,dp(6),0,dp(6));
            cover=new ImageView(MainActivity.this); cover.setScaleType(ImageView.ScaleType.CENTER_CROP);
            FrameLayout frame=new FrameLayout(MainActivity.this); frame.addView(cover,-1,-1);
            preview=button("▶",()->toggle(song));preview.setPadding(0,0,0,0);preview.setTextColor(0xffffffff);
            android.graphics.drawable.GradientDrawable bg=new android.graphics.drawable.GradientDrawable();bg.setColor(0xaa151515);bg.setCornerRadius(dp(18));preview.setBackground(bg);
            frame.addView(preview,new FrameLayout.LayoutParams(dp(36),dp(36),Gravity.CENTER));addView(frame,dp(60),dp(60));
            setOnClickListener(v->showDetail(this));
            LinearLayout info=new LinearLayout(MainActivity.this); info.setPadding(dp(10),0,0,0);
            info.setOrientation(LinearLayout.VERTICAL); addView(info,new LinearLayout.LayoutParams(0,-2,1));
            title=text("",18); artist=text("",14); title.setSingleLine(); artist.setSingleLine(); info.addView(title); info.addView(artist);
            LinearLayout actions=new LinearLayout(MainActivity.this); info.addView(actions);
            actions.addView(button("下载 LRC",()->download(song,false))); actions.addView(button("下载音频",()->download(song,true)));
        }
        void bind(JSONObject s){
            song=s; updatePreview(); String name=s.optString("name"); title.setText(name);
            JSONArray artists=s.optJSONArray("ar"); StringBuilder a=new StringBuilder();
            if(artists!=null)for(int i=0;i<artists.length();i++){
                JSONObject person=artists.optJSONObject(i); if(person==null)continue;
                if(a.length()>0)a.append(" / "); a.append(person.optString("name"));
            }
            artist.setText(a); JSONObject album=s.optJSONObject("al");
            String url=album==null?"":album.optString("picUrl","");
            cover.setImageResource(android.R.drawable.ic_media_play); cover.setContentDescription("暂无封面");
            if(url.isEmpty())return;
            Bitmap loaded=covers.get(url);
            if(loaded!=null){showCover(loaded,name); return;}
            artwork.execute(()->{
                try {
                    Bitmap image=Net.cover(url);
                    if(image!=null){
                        covers.put(url,image);
                        ui.post(()->{if(song==s && !isDestroyed())showCover(image,name);});
                    }
                } catch(Exception ignored){ /* Keep placeholder if artwork is unavailable. */ }
            });
        }
        void updatePreview(){
            if(song==null)return;
            boolean on=playing && track.equals(song.optString("id"));
            preview.setText(on?"Ⅱ":"▶");preview.setContentDescription((on?"暂停试听 ":"播放试听 ")+song.optString("name"));
        }
        void showCover(Bitmap bitmap,String name){cover.setImageBitmap(bitmap);cover.setContentDescription(name+"，专辑封面");}
    }
    private final class Songs extends BaseAdapter {
        final JSONArray songs;
        Songs(JSONArray songs){this.songs=songs;}
        public int getCount(){return songs.length();}
        public JSONObject getItem(int pos){return songs.optJSONObject(pos);}
        public long getItemId(int pos){return getItem(pos).optLong("id");}
        public View getView(int pos,View old,ViewGroup parent){
            Row row=old instanceof Row?(Row)old:new Row(); row.bind(getItem(pos)); return row;
        }
    }
    private void download(JSONObject song,boolean audio){
        if(saving){Toast.makeText(this,"正在保存，请稍候",Toast.LENGTH_SHORT).show();return;}
        saving=true; int token=generation; status.setText(audio?"正在下载音频…":"正在下载歌词…");
        requests.execute(()->{
            File tmp=null; String result;
            try {
                tmp=File.createTempFile("export-",null,getCacheDir());
                String ext="lrc";
                if(audio)ext=Net.audio(song,tmp); else Net.lyrics(song,tmp);
                String name=Net.save(getContentResolver(),song,tmp,ext);
                result="已保存至 下载/网易云歌词/"+name;
            } catch(Exception e){result=reason(e);}
            finally {if(tmp!=null)tmp.delete();}
            String msg=result;
            ui.post(()->{saving=false;if(active(token))status.setText(msg);});
        });
    }
    private MediaPlayer player;
    private int playRequest;
    private String track="";
    private boolean ready, playing, dragging;
    private JSONObject detailSong;
    private LinearLayout savedPage;
    private TextView savedStatus, clock;
    private Button control;
    private SeekBar seek;
    private final Runnable tick=new Runnable(){
        @Override public void run(){
            if(detailSong!=null){updateTransport();ui.postDelayed(this,900);}
        }
    };

    private void releasePlayer(){
        playRequest++; playing=false; ready=false; track="";
        if(player!=null){player.release();player=null;}
    }
    private void refreshButtons(){
        if(results!=null)for(int i=0;i<results.getChildCount();i++){
            View v=results.getChildAt(i); if(v instanceof Row)((Row)v).updatePreview();
        }
        if(detailSong!=null)updateTransport();
    }
    private void toggle(JSONObject song){
        String id=song.optString("id");
        if(track.equals(id)){
            playing=!playing;
            if(ready){if(playing)player.start();else player.pause();}
            refreshButtons();return;
        }
        releasePlayer(); int token=playRequest; track=id; playing=true;refreshButtons();
        requests.execute(()->{
            try{
                JSONArray items=Net.api("/api/song/enhance/player/url","ids","["+id+"]","br","128000").optJSONArray("data");
                JSONObject item=items==null?null:items.optJSONObject(0);
                if(item==null || !id.equals(item.optString("id")) || item.isNull("url"))throw new IOException("当前帐号暂无这首歌的试听音源");
                String url=Net.media(item.getString("url")).toString();
                ui.post(()->{
                    if(token!=playRequest || isDestroyed())return;
                    try{
                        player=new MediaPlayer();
                        player.setAudioAttributes(new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build());
                        player.setOnErrorListener((mp,what,extra)->{playFailed(token,"音频播放失败，请重试");return true;});
                        player.setOnPreparedListener(mp->{
                            if(token!=playRequest)return;
                            ready=true;if(playing)mp.start();refreshButtons();
                        });
                        player.setOnCompletionListener(mp->{
                            if(token!=playRequest)return;
                            playing=false;mp.seekTo(0);refreshButtons();
                        });
                        player.setDataSource(url);player.prepareAsync();
                    }catch(Exception e){playFailed(token,reason(e));}
                });
            }catch(Exception e){ui.post(()->playFailed(token,reason(e)));}
        });
    }
    private void playFailed(int token,String message){
        if(token!=playRequest)return;
        releasePlayer();refreshButtons();status.setText(message);
    }
    private String timeLabel(int millis){
        int seconds=Math.max(0,millis/1000);
        return String.format(java.util.Locale.ROOT,"%d:%02d",seconds/60,seconds%60);
    }
    private void updateTransport(){
        boolean same=track.equals(detailSong.optString("id"));
        boolean live=same && ready;
        int total=live?player.getDuration():detailSong.optInt("dt");
        int pos=live?player.getCurrentPosition():0;
        seek.setEnabled(live && total>0);seek.setMax(Math.max(total,1));
        if(!dragging)seek.setProgress(pos);
        clock.setText(timeLabel(dragging?seek.getProgress():pos)+" / "+timeLabel(total));
        control.setText(same && playing?"暂停":"开始播放");
    }
    private void showDetail(Row row){
        JSONObject song=row.song;
        if(detailSong!=null || song==null)return;
        savedPage=page;savedStatus=status;detailSong=song;
        page("歌曲详情");
        LinearLayout header=new LinearLayout(this);header.setGravity(Gravity.CENTER_VERTICAL);
        header.setPadding(0,dp(12),0,dp(16));
        ImageView image=new ImageView(this);image.setScaleType(ImageView.ScaleType.CENTER_CROP);
        image.setImageDrawable(row.cover.getDrawable());header.addView(image,dp(84),dp(84));
        LinearLayout meta=new LinearLayout(this);meta.setOrientation(LinearLayout.VERTICAL);
        meta.setPadding(dp(14),0,0,0);
        TextView title=text(song.optString("name"),22);title.setTypeface(Typeface.DEFAULT,Typeface.BOLD);
        meta.addView(title);meta.addView(text(row.artist.getText().toString(),16));header.addView(meta);page.addView(header);
        page.addView(text("歌词",19));TextView words=text("正在获取歌词…",18);
        words.setLineSpacing(dp(6),1);words.setTextIsSelectable(true);
        ScrollView scroll=new ScrollView(this);scroll.setBackgroundColor(0xfff6f6f8);scroll.setPadding(dp(12),dp(12),dp(12),dp(12));
        scroll.addView(words);page.addView(scroll,new LinearLayout.LayoutParams(-1,0,1));page.addView(status);
        clock=text("",14);clock.setTypeface(Typeface.MONOSPACE);page.addView(clock);
        seek=new SeekBar(this);seek.setContentDescription("歌曲进度");page.addView(seek,-1,dp(48));
        seek.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener(){
            public void onStartTrackingTouch(SeekBar b){dragging=true;}
            public void onStopTrackingTouch(SeekBar b){dragging=false;if(ready && track.equals(song.optString("id")))player.seekTo(b.getProgress());}
            public void onProgressChanged(SeekBar b,int value,boolean user){if(user)clock.setText(timeLabel(value)+" / "+timeLabel(b.getMax()));}
        });
        control=button("开始播放",()->toggle(song));page.addView(control);tick.run();
        int token=generation;
        requests.execute(()->{
            try{
                JSONObject lyrics=Net.api("/api/song/lyric","id",song.optString("id"),"lv","-1").optJSONObject("lrc");
                String content=lyrics==null?"":lyrics.optString("lyric","").replaceAll("\\[[0-9]+:[0-9.:]+\\][ \\t]*","").trim();
                ui.post(()->{if(active(token))words.setText(content.isEmpty()?"暂无歌词":content);});
            }catch(Exception e){ui.post(()->{if(active(token))words.setText(reason(e));});}
        });
    }
    private void leaveDetail(){
        ui.removeCallbacks(tick);generation++;detailSong=null;dragging=false;
        page=savedPage;status=savedStatus;savedPage=null;savedStatus=null;setContentView(page);refreshButtons();
    }
    @Override protected void onStop(){
        super.onStop();
        if(playing){playing=false;if(ready)player.pause();refreshButtons();}
    }

    @Override public void onBackPressed(){if(detailSong!=null)leaveDetail();else if(searching){releasePlayer();login();}else super.onBackPressed();}
    @Override protected void onDestroy(){releasePlayer();generation++; ui.removeCallbacksAndMessages(null); requests.shutdownNow();artwork.shutdownNow();super.onDestroy();}
}

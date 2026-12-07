package app.lyricdesk.mobile;

import android.app.*;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.media.*;
import android.media.session.MediaSession;
import android.media.session.PlaybackState;
import android.os.*;
import org.json.*;
import java.io.IOException;
import java.util.concurrent.*;

public final class PlaybackService extends Service {
    final class LocalBinder extends Binder {
        PlaybackService service() { return PlaybackService.this; }
    }
    interface Listener { void changed(String error); }

    private final ExecutorService network = Executors.newSingleThreadExecutor();
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final LocalBinder binder = new LocalBinder();
    private MediaPlayer player;
    private android.graphics.Bitmap artwork;
    private String artist="";
    private MediaSession session;
    private AudioManager audio;
    private AudioFocusRequest focus;
    private String track = "", title = "";
    private int generation;
    private boolean ready, playing, foreground;
    Listener listener;

    @Override public void onCreate() {
        super.onCreate();
        audio = getSystemService(AudioManager.class);
        AudioAttributes attributes = new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build();
        focus = new AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN).setAudioAttributes(attributes)
                .setOnAudioFocusChangeListener(change -> { if (change < 0 && playing) pause(); }, ui).build();
        session = new MediaSession(this, "LyricPreview");
        session.setCallback(new MediaSession.Callback() {
            @Override public void onSeekTo(long ms) { seek((int)Math.min(Integer.MAX_VALUE,Math.max(0,ms))); }
            @Override public void onPause() { pause(); }
            @Override public void onPlay() { if (!playing && player != null) resume(); }
        });
        getSystemService(NotificationManager.class).createNotificationChannel(
                new NotificationChannel("preview", "音乐试听", NotificationManager.IMPORTANCE_LOW));
    }
    @Override public IBinder onBind(Intent intent) { return binder; }
    @Override public int onStartCommand(Intent intent,int flags,int id) { if(intent!=null && "pause".equals(intent.getAction()) && playing)pause();
        else if(intent!=null && "play".equals(intent.getAction()) && !playing && player!=null)resume();
        return START_NOT_STICKY; }

    boolean current(JSONObject song) { return song != null && track.equals(song.optString("id")); }
    boolean playing(JSONObject song) { return current(song) && playing; }
    boolean ready(JSONObject song) { return current(song) && ready; }
    int duration() { return ready ? player.getDuration() : 0; }
    int position() { return ready ? player.getCurrentPosition() : 0; }
    void seek(int ms) { if (ready) { player.seekTo(ms,MediaPlayer.SEEK_CLOSEST); } }
    private void changed(String error) {
        int state = playing ? (ready ? PlaybackState.STATE_PLAYING : PlaybackState.STATE_BUFFERING) : PlaybackState.STATE_PAUSED;
        session.setPlaybackState(new PlaybackState.Builder().setActions(PlaybackState.ACTION_PAUSE | PlaybackState.ACTION_PLAY | PlaybackState.ACTION_SEEK_TO)
                .setState(state, position(), ready && playing ? 1f : 0f).build());
        if (listener != null) listener.changed(error);
    }
    private void metadata() {
        MediaMetadata.Builder meta = new MediaMetadata.Builder()
                .putString(MediaMetadata.METADATA_KEY_TITLE,title).putString(MediaMetadata.METADATA_KEY_ARTIST,artist)
                .putLong(MediaMetadata.METADATA_KEY_DURATION,duration());
        if(artwork!=null)meta.putBitmap(MediaMetadata.METADATA_KEY_ART,artwork);
        session.setMetadata(meta.build());
    }
    private Notification notification(boolean active) {
        Intent open = new Intent(this, MainActivity.class).setAction(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_LAUNCHER).setFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        Intent transport=new Intent(this,PlaybackService.class).setAction(active?"pause":"play");
        PendingIntent action=PendingIntent.getService(this,active?1:2,transport,PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_UPDATE_CURRENT);
        return new Notification.Builder(this,"preview")
                .setSmallIcon(android.R.drawable.ic_media_play).setContentTitle(title).setContentText(artist).setLargeIcon(artwork)
                .setOngoing(active).setOnlyAlertOnce(true)
                .setContentIntent(PendingIntent.getActivity(this,0,open,PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT))
                .addAction(active?android.R.drawable.ic_media_pause:android.R.drawable.ic_media_play,active?"暂停":"播放",action)
                .setStyle(new Notification.MediaStyle().setMediaSession(session.getSessionToken()).setShowActionsInCompactView(0)).build();
    }
    private void beginForeground() {
        startService(new Intent(this,PlaybackService.class));
        startForeground(125,notification(true),ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK);
        foreground=true;
    }
    private void endForeground(boolean keepCard) {
        if (!foreground) {
            if(!keepCard)getSystemService(NotificationManager.class).cancel(125);
            return;
        }
        audio.abandonAudioFocusRequest(focus);
        stopForeground(keepCard ? STOP_FOREGROUND_DETACH : STOP_FOREGROUND_REMOVE);
        if(keepCard)getSystemService(NotificationManager.class).notify(125,notification(false));
        stopSelf();
        foreground=false;
    }
    private void pause() {
        playing=false;
        if (ready) player.pause();
        changed(null); endForeground(true);
    }
    private boolean resume() {
        beginForeground();
        if (audio.requestAudioFocus(focus) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
            playing=false; endForeground(false); changed("当前暂时无法播放音频"); return false;
        }
        playing=true;
        if (ready) player.start();
        changed(null); return true;
    }
    void clear() {
        generation++; ready=false; playing=false; track="";
        if (player!=null) { player.release(); player=null; }
        session.setActive(false); endForeground(false); changed(null);
    }
    void toggle(JSONObject song) {
        if (current(song)) { if (playing) pause(); else resume(); return; }
        clear();
        track=song.optString("id"); title=song.optString("name");artwork=null;
        java.util.ArrayList<String> artists=new java.util.ArrayList<>();
        JSONArray names=song.optJSONArray("ar");
        if(names!=null)for(int i=0;i<names.length();i++){JSONObject entry=names.optJSONObject(i);if(entry!=null)artists.add(entry.optString("name"));}
        artist=String.join(" / ",artists);
        String id=track; int token=generation;
        metadata();
        session.setActive(true);
        if (!resume()) { clear(); return; }
        network.execute(()->{
            try {
                JSONArray items=Net.api("/api/song/enhance/player/url","ids","["+id+"]","br","128000").optJSONArray("data");
                JSONObject item=items==null?null:items.optJSONObject(0);
                if(item==null || !id.equals(item.optString("id")) || item.isNull("url"))
                    throw new IOException("当前帐号暂无这首歌的试听音源");
                String url=Net.media(item.getString("url")).toString();
                ui.post(()->prepare(token,url));
                JSONObject album=song.optJSONObject("al");
                if(album!=null && !album.isNull("picUrl")) {
                    try {
                        android.graphics.Bitmap bitmap=Net.cover(album.getString("picUrl"));
                        ui.post(()->{if(token==generation && bitmap!=null){
                            artwork=bitmap;metadata();
                            getSystemService(NotificationManager.class).notify(125,notification(playing));
                        }});
                    }catch(Exception ignored){ /* Audio remains available without artwork. */ }
                }
            } catch(Exception e) { ui.post(()->failed(token,e.getLocalizedMessage())); }
        });
    }
    private void failed(int token,String message) {
        if (generation!=token) return;
        clear(); changed(message==null?"音频播放失败，请重试":message);
    }
    private void prepare(int token,String url) {
        if (generation!=token) return;
        try {
            player=new MediaPlayer();
            player.setAudioAttributes(focus.getAudioAttributes());
            player.setWakeMode(this, PowerManager.PARTIAL_WAKE_LOCK);
            player.setOnErrorListener((mp,what,extra)->{failed(token,"音频播放失败，请重试");return true;});
            player.setOnPreparedListener(mp->{
                if (generation!=token)return;
                ready=true;
                metadata();
                if (playing) mp.start(); changed(null);
            });
            player.setOnSeekCompleteListener(mp->{ if (generation==token) changed(null); });
            player.setOnCompletionListener(mp->{if (generation==token){ pause(); mp.seekTo(0); }});
            player.setDataSource(url);
            player.prepareAsync();
        } catch(Exception e) {failed(token,e.getLocalizedMessage());}
    }
    @Override public void onDestroy() {
        listener=null; clear(); session.release(); network.shutdownNow(); super.onDestroy();
    }
}

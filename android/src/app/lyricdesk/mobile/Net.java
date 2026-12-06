package app.lyricdesk.mobile;

import android.content.ContentResolver;
import android.content.ContentValues;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.media.MediaMetadataRetriever;
import android.net.Uri;
import android.os.Environment;
import android.provider.MediaStore;
import android.webkit.CookieManager;
import com.google.zxing.BarcodeFormat;
import com.google.zxing.common.BitMatrix;
import com.google.zxing.qrcode.QRCodeWriter;
import org.json.JSONArray;
import org.json.JSONObject;
import java.net.*;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.Map;
import java.util.Locale;
import java.util.regex.Pattern;

final class Net {
    static final String SITE = "https://music.163.com";
    static final Pattern TIMED = Pattern.compile("(?m)^\\[\\d+:\\d{2}(?:[.:]\\d+)?\\]");
    static HttpURLConnection open(URL url) throws IOException {
        HttpURLConnection c = (HttpURLConnection)url.openConnection();
        c.setConnectTimeout(15000);
        c.setReadTimeout(30000);
        c.setRequestProperty("Referer", SITE + "/");
        return c;
    }
    static JSONObject api(String path, String... params) throws Exception {
        Uri.Builder uri = Uri.parse(SITE + path).buildUpon();
        for (int i=0; i<params.length; i+=2) uri.appendQueryParameter(params[i],params[i+1]);
        HttpURLConnection c = open(new URL(uri.build().toString()));
        try {
            CookieManager jar = CookieManager.getInstance();
            String cookie = jar.getCookie(SITE);
            if (cookie != null) c.setRequestProperty("Cookie",cookie);
            try (InputStream in=c.getInputStream(); ByteArrayOutputStream bytes=new ByteArrayOutputStream()) {
                copy(in,bytes);
                for (Map.Entry<String,List<String>> h: c.getHeaderFields().entrySet())
                    if ("Set-Cookie".equalsIgnoreCase(h.getKey()))
                        for (String v: h.getValue()) jar.setCookie(SITE,v);
                jar.flush();
                return new JSONObject(bytes.toString("UTF-8"));
            }
        } finally { c.disconnect(); }
    }
    static long copy(InputStream in, OutputStream out) throws IOException {
        byte[] buffer = new byte[32768];
        long total=0;
        for (int n; (n=in.read(buffer))!=-1;) {out.write(buffer,0,n); total+=n;}
        return total;
    }
    static URL media(String url) throws Exception {
        Uri u=Uri.parse(url);
        if (u.getHost()==null || !("http".equals(u.getScheme()) || "https".equals(u.getScheme())))
            throw new IOException("无效的媒体地址");
        return new URL(u.buildUpon().scheme("https").build().toString());
    }
    static Bitmap cover(String url) throws Exception {
        HttpURLConnection c=open(media(url+(url.contains("?")?"&":"?")+"param=180y180"));
        try (InputStream in=c.getInputStream()) {return BitmapFactory.decodeStream(in);}
        finally {c.disconnect();}
    }
    static Bitmap qr(String key) throws Exception {
        BitMatrix matrix = new QRCodeWriter().encode(SITE+"/login?codekey="+Uri.encode(key),BarcodeFormat.QR_CODE,480,480);
        int[] pixels=new int[480*480];
        for(int y=0;y<480;y++) for(int x=0;x<480;x++) pixels[y*480+x]=matrix.get(x,y)?0xff000000:0xffffffff;
        return Bitmap.createBitmap(pixels,480,480,Bitmap.Config.ARGB_8888);
    }
    static void lyrics(JSONObject song, File out) throws Exception {
        JSONObject j=api("/api/song/lyric","id",song.getString("id"),"lv","-1","kv","-1","tv","-1");
        JSONObject lrc=j.optJSONObject("lrc");
        String text=lrc==null?"":lrc.optString("lyric","");
        if (!TIMED.matcher(text).find()) throw new IOException("这首歌暂无带时间轴的歌词");
        try (OutputStream stream=new FileOutputStream(out)) {stream.write(text.getBytes(StandardCharsets.UTF_8));}
    }
    static String audio(JSONObject song, File out) throws Exception {
        String id=song.getString("id");
        JSONObject p=song.optJSONObject("privilege");
        boolean free=p!=null && p.optInt("fee",-1)==0 && p.optInt("dl")>=128000 && p.optInt("st")>=0;
        JSONObject result=free?api("/api/song/enhance/player/url","ids","["+id+"]","br","128000"):
                api("/api/song/enhance/download/url","id",id,"br","128000");
        JSONArray list=result.optJSONArray("data");
        JSONObject item=list==null?result.optJSONObject("data"):list.optJSONObject(0);
        if(item==null || item.optInt("code")!=200 || !id.equals(item.optString("id")) || !item.isNull("freeTrialInfo") || item.isNull("url"))
            throw new IOException("当前帐号暂无这首歌曲的完整音频下载权限");
        String ext=item.optString("type").toLowerCase(Locale.ROOT);
        if (!ext.matches("mp3|aac|m4a|flac|wav")) throw new IOException("暂不支持此音频格式");
        HttpURLConnection c=open(media(item.getString("url")));
        try (InputStream in=c.getInputStream(); OutputStream stream=new FileOutputStream(out)) {
            long size=copy(in,stream), expected=item.optLong("size");
            if (size==0 || (expected>0 && expected!=size)) throw new IOException("音频下载不完整");
        } finally {c.disconnect();}
        MediaMetadataRetriever reader=new MediaMetadataRetriever();
        try {
            reader.setDataSource(out.getPath());
            String duration=reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION);
            if (duration==null || Long.parseLong(duration)<=0) throw new IOException("音频不可读取");
        } finally {reader.release();}
        return ext;
    }
    static String save(ContentResolver resolver, JSONObject song, File file, String ext) throws IOException {
        String name=song.optString("name","歌曲").replaceAll("[/\\\\:\\p{Cntrl}]","_");
        if(name.codePointCount(0,name.length())>48) name=name.substring(0,name.offsetByCodePoints(0,48));
        name += "."+ext;
        ContentValues values=new ContentValues();
        values.put(MediaStore.Downloads.DISPLAY_NAME,name);
        String mime="lrc".equals(ext)?"application/lrc":"mp3".equals(ext)?"audio/mpeg":"m4a".equals(ext)?"audio/mp4":"audio/"+ext;
        values.put(MediaStore.Downloads.MIME_TYPE,mime);
        values.put(MediaStore.Downloads.RELATIVE_PATH,Environment.DIRECTORY_DOWNLOADS+"/网易云歌词");
        values.put(MediaStore.Downloads.IS_PENDING,1);
        Uri uri=resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI,values);
        if (uri==null) throw new IOException("无法创建下载文件");
        try {
            try (InputStream in=new FileInputStream(file); OutputStream out=resolver.openOutputStream(uri)) {
                if (out==null || copy(in,out)!=file.length()) throw new IOException("文件保存失败");
            }
            values.clear(); values.put(MediaStore.Downloads.IS_PENDING,0);
            if (resolver.update(uri,values,null,null)!=1) throw new IOException("文件保存失败");
            return name;
        } catch (RuntimeException|IOException e) {resolver.delete(uri,null,null); throw e;}
    }
}

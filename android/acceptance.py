"""Drive the installed release APK through the Android UI and read back both downloads."""
import io
import json
import urllib.parse
import urllib.request
from PIL import Image
import zxingcpp
import re
import shlex
import subprocess
import time
import xml.etree.ElementTree as ET
import uiautomator2 as u2
from pathlib import Path


def adb(*args):
    return subprocess.check_output(["adb", *args], timeout=35).decode().strip()


device = u2.connect()
device.jsonrpc.setConfigurator({"waitForIdleTimeout": 0, "waitForSelectorTimeout": 0})


def snapshot():
    return ET.fromstring(device.dump_hierarchy())


def wait_node(attr, value, timeout=65):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        root = snapshot()
        labels = {n.get("text"): n for n in root.iter("node")}
        if "Pixel Launcher isn't responding" in labels and "Close app" in labels:
            tap(labels["Close app"])
            adb("shell","am start -W -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -f 0x10200000 -n app.lyricdesk.mobile/.MainActivity")
            continue
        for node in root.iter("node"):
            if node.get(attr) == value:
                return node
        time.sleep(1)
    raise AssertionError((attr, value, [n.get("text") for n in root.iter("node") if n.get("text")]))


def tap(node):
    x, y, x2, y2 = map(int, re.findall(r"\d+", node.get("bounds")))
    adb("shell", "input", "tap", str((x+x2)//2), str((y+y2)//2))


def view(query):
    adb("shell", "am force-stop app.lyricdesk.mobile")
    adb("shell", "am start -W -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -f 0x10200000 -n app.lyricdesk.mobile/.MainActivity")
    for attempt in range(3):
        try:
            wait_node("content-desc", "网易云登录二维码", 30)
            break
        except AssertionError:
            if attempt == 2:
                raise
            tap(wait_node("text", "刷新二维码"))
    if query == "Hello":
        def displayed_key():
            png = subprocess.check_output(["adb","exec-out","screencap","-p"])
            decoded = zxingcpp.read_barcode(Image.open(io.BytesIO(png)))
            assert decoded, "displayed QR unreadable"
            link = urllib.parse.urlparse(decoded.text)
            assert (link.scheme,link.netloc,link.path) == ("https","music.163.com","/login")
            return urllib.parse.parse_qs(link.query)["codekey"][0]
        def status(key):
            params = urllib.parse.urlencode(dict(type=3,key=key,timestamp=int(time.time()*1000)))
            with urllib.request.urlopen("https://music.163.com/api/login/qrcode/client/login?"+params,timeout=20) as response:
                return json.load(response)["code"]
        first = displayed_key()
        assert status(first) == 801
        tap(wait_node("text","刷新二维码"))
        wait_node("content-desc","网易云登录二维码")
        second = displayed_key()
        assert first != second and status(second) == 801 and status("invalid-lyric-qr") == 800
        print("Displayed QR decoded; original and refreshed codes waiting, invalid code expired.",flush=True)
    tap(wait_node("text", "进入歌曲搜索"))
    tap(wait_node("class", "android.widget.EditText"))
    adb("shell", "input text " + shlex.quote(query.replace(" ", "%s")))
    tap(wait_node("text", "搜索"))
    wait_node("text", "搜索结果")


def export(title, action, ext):
    # Scope the button to the row containing the exact song name.
    root = snapshot()
    for row in root.iter("node"):
        if row.get("class") != "android.widget.ListView":
            continue
        for child in row:
            elements = list(child.iter("node"))
            if any(n.get("text") == title for n in elements):
                tap(next(n for n in elements if n.get("text") == action))
                name = title + "." + ext
                wait_node("text", "已保存至 下载/网易云歌词/" + name, 100)
                adb("pull", "/sdcard/Download/网易云歌词/" + name, name)
                return Path(name)
    raise AssertionError("song row missing: " + title)


view("Hello")
lyrics = export("Hello", "下载 LRC", "lrc")
rows = re.findall(r"^\[\d+:\d{2}", lyrics.read_text(encoding="utf-8"), re.M)
assert rows
print("LRC verified:", len(rows), "timed lines", flush=True)
view("Hello (BPM) 2024")
wait_node("content-desc", "Hello (BPM) 2024，专辑封面")
audio = export("Hello (BPM) 2024", "下载音频", "mp3")
decoder = subprocess.run(["ffmpeg", "-nostdin", "-v", "error", "-xerror", "-i", str(audio), "-f", "null", "-"], check=True)
seconds = float(subprocess.check_output(["ffprobe","-v","error","-show_entries","format=duration","-of","csv=p=0",str(audio)]))
assert seconds > 30
print(f"Android acceptance 5/5. MP3 verified: {audio.stat().st_size} bytes, {seconds:.2f} seconds", flush=True)


def picture(name):
    folder = Path("screenshots")
    folder.mkdir(exist_ok=True)
    (folder / (name + ".png")).write_bytes(subprocess.check_output(["adb", "exec-out", "screencap", "-p"]))


def position():
    for node in snapshot().iter("node"):
        match = re.fullmatch(r"(\d+):(\d+) / \d+:\d+", node.get("text", ""))
        if match:
            return int(match[1])*60 + int(match[2])
    return -1


def wait_position(minimum):
    deadline = time.monotonic() + 60
    while time.monotonic() < deadline:
        if position() >= minimum:
            return
    raise AssertionError("playback did not reach " + str(minimum))


def open_row(title):
    root = snapshot()
    listing = next(n for n in root.iter("node") if n.get("class") == "android.widget.ListView")
    tap(next(n for n in listing.iter("node") if n.get("text") == title))


title = "Hello (BPM) 2024"
tap(wait_node("content-desc", "播放试听 " + title))
open_row(title)
wait_node("text", "歌曲详情")
wait_position(2)
tap(wait_node("text", "暂停"))
paused = position()
time.sleep(2)
assert abs(position() - paused) <= 1
slider = wait_node("content-desc", "歌曲进度")
x, y, x2, y2 = map(int, re.findall(r"\d+", slider.get("bounds")))
adb("shell", "input", "tap", str((x+x2)//2), str((y+y2)//2))
wait_position(40)
before = position()
tap(wait_node("text", "开始播放"))
wait_position(before + 2)
picture("android-playing")
at_home = position()
adb("shell", "input keyevent KEYCODE_HOME")
time.sleep(2)
assert device.app_current()["package"] != "app.lyricdesk.mobile"
services = adb("shell","dumpsys","activity","services","app.lyricdesk.mobile")
assert "PlaybackService" in services and "isForeground=true" in services, services
time.sleep(13)
adb("shell", "am start -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -f 0x10200000 -n app.lyricdesk.mobile/.MainActivity")
wait_node("text", "暂停")
after_home = position()
assert after_home - at_home >= 13, (at_home,after_home)
print(f"Android background playback verified: {at_home}s to {after_home}s", flush=True)
picture("android-returned")
adb("shell","input keyevent KEYCODE_HOME")
adb("shell","cmd statusbar expand-settings")
def media_action(verb):
    for _ in range(12):
        root=snapshot()
        for n in root.iter("node"):
            if n.get("content-desc","").lower() == verb:
                return n
        time.sleep(0.5)
    raise AssertionError([(n.get("text"),n.get("content-desc"),n.get("resource-id")) for n in root.iter("node")])
pause_control=media_action("pause")
assert title in ET.tostring(snapshot(), encoding="unicode")
picture("android-system")
tap(pause_control)
tap(media_action("play"))
media_action("pause")
adb("shell","cmd statusbar collapse")
adb("shell", "am start -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -f 0x10200000 -n app.lyricdesk.mobile/.MainActivity")
wait_node("text","暂停")
tap(wait_node("text","暂停"))
paused_at = position()
adb("shell","input keyevent KEYCODE_HOME")
time.sleep(5)
adb("shell", "am start -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -f 0x10200000 -n app.lyricdesk.mobile/.MainActivity")
wait_node("text","开始播放")
assert abs(position()-paused_at) <= 1
view("Hello")
wait_node("content-desc", "Hello，专辑封面")
picture("android-search")
open_row("Hello")
wait_node("text", "歌曲详情")
for _ in range(20):
    if any("Adele" in n.get("text","") and "\n" in n.get("text","") for n in snapshot().iter("node")):
        break
else:
    raise AssertionError("song lyrics missing")
picture("android-detail")
print("Preview, detail lyrics, pause, seek and resume verified", flush=True)

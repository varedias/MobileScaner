import subprocess, sys, re, time, os, xml.etree.ElementTree as ET
ADB = r"C:\Users\saving\AppData\Local\Android\Sdk\platform-tools\adb.exe"
OUT = r"G:\NewCapture\PointTrail-Flutter\build\phase2_bench"

def adb(*args, timeout=25, binary=False):
    r = subprocess.run([ADB, *args], capture_output=True, timeout=timeout)
    if binary:
        return r.stdout
    return r.stdout.decode("utf-8", "replace")

def dump():
    adb("shell", "uiautomator", "dump", "/sdcard/ui.xml")
    xml = adb("shell", "cat", "/sdcard/ui.xml")
    out = []
    try:
        root = ET.fromstring(xml)
    except Exception:
        return out
    for n in root.iter("node"):
        t = n.attrib.get("text", "")
        desc = n.attrib.get("content-desc", "")
        b = n.attrib.get("bounds", "")
        if t or desc:
            out.append((t, desc, b))
    return out

def texts():
    for t, d, b in dump():
        print(repr(t), repr(d), b)

def find(text, contains=True):
    for t, d, b in dump():
        if (text in t) or (text in d):
            return b
    return None

def center(b):
    m = re.match(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", b)
    x1,y1,x2,y2 = map(int, m.groups())
    return (x1+x2)//2, (y1+y2)//2

def tap(text, contains=True):
    b = find(text, contains)
    if not b:
        print("NOT FOUND", text); return False
    x,y = center(b)
    adb("shell", "input", "tap", str(x), str(y))
    print("TAP", text, x, y); return True

def tapxy(x,y):
    adb("shell", "input", "tap", str(x), str(y))

def swipe(x1,y1,x2,y2,ms=400):
    adb("shell", "input", "swipe", str(x1), str(y1), str(x2), str(y2), str(ms))

def shot(name):
    adb("shell", "screencap", "-p", "/sdcard/ptshot.png", timeout=25)
    data = adb("exec-out", "cat", "/sdcard/ptshot.png", binary=True)
    path = os.path.join(OUT, name)
    open(path, "wb").write(data)
    print("SHOT", path, len(data))

if __name__ == "__main__":
    cmd = sys.argv[1]
    if cmd == "texts": texts()
    elif cmd == "tap": tap(sys.argv[2], contains=(len(sys.argv)<4 or sys.argv[3]!="exact"))
    elif cmd == "tapxy": tapxy(int(sys.argv[2]), int(sys.argv[3]))
    elif cmd == "swipe": swipe(*map(int, sys.argv[2:6]))
    elif cmd == "shot": shot(sys.argv[2])
    elif cmd == "key": adb("shell", "input", "keyevent", sys.argv[2])

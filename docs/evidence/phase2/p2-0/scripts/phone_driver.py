import os, sys, time, subprocess
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import phone_reg as R

OUT = R.OUT

def logcat():
    return R.adb("logcat", "-d", "-s", "flutter", timeout=25)

def save_log(name):
    txt = logcat()
    lines = [l for l in txt.splitlines() if "PTPERF" in l]
    path = os.path.join(OUT, name)
    open(path, "w", encoding="utf-8").write("\n".join(lines) + "\n")
    print("LOG", path, "lines", len(lines))
    for l in lines:
        if "PTPERF_EVENT" in l:
            print(l[l.find("PTPERF"):])

def clear():
    R.adb("logcat", "-c")

def wait(ms):
    time.sleep(ms / 1000.0)

def scenario(name):
    if name == "focus":
        clear(); wait(150)
        R.tap("聚焦"); wait(350)
        R.adb("shell", "input", "tap", "1400", "700"); wait(1400)
        R.shot("p2-phone-focus.png")
        for t,d,b in R.dump()[:24]: print(repr(t), repr(d), b)
        save_log("baseline_focus.log")
    elif name == "exitfocus":
        R.tap("退出"); wait(500)
    elif name == "fp_to_orbit":
        clear(); wait(200)
        R.adb("shell", "input", "swipe", "1500", "750", "850", "650", "350"); wait(1600)
        R.shot("p2-phone-fp-to-orbit.png")
        save_log("baseline_fp_to_orbit.log")
        for t,d,b in R.dump()[:15]: print(repr(t), repr(d), b)
    elif name == "orbit_drag":
        clear(); wait(200)
        for i in range(4):
            x1 = 1500 - i * 120
            R.adb("shell", "input", "swipe", str(x1), "760", str(x1 - 520), "690", "550")
            wait(120)
        wait(900)
        R.shot("p2-phone-orbit-drag.png")
        save_log("baseline_orbit_drag.log")
    elif name == "return_fp":
        clear(); wait(200)
        R.tap("回到第一人称"); wait(1600)
        R.shot("p2-phone-return-fp.png")
        save_log("baseline_return_fp.log")
        for t,d,b in R.dump()[:15]: print(repr(t), repr(d), b)
    elif name == "selection":
        clear(); wait(150)
        R.tap("工具"); wait(450)
        R.tap("开始选区"); wait(400)
        def ev(*args):
            R.adb("shell", "input", "motionevent", *args)
        ev("DOWN", "1250", "650"); wait(60)
        for x,y in [(1500,650),(1500,800),(1250,800),(1250,650)]:
            ev("MOVE", str(x), str(y)); wait(60)
        ev("UP", "1250", "650"); wait(1400)
        R.shot("p2-phone-selection.png")
        for t,d,b in R.dump()[:22]: print(repr(t), repr(d), b)
        save_log("baseline_selection.log")
    elif name == "clear_selection":
        R.tap("工具"); wait(450)
        R.tap("清除选区"); wait(450)
        R.tap("关闭"); wait(450)
    elif name == "density_panel":
        R.adb("shell", "input", "tap", "2277", "1148"); wait(500)
        R.adb("shell", "input", "swipe", "2150", "950", "2150", "350", "350"); wait(500)
        for t,d,b in R.dump()[:30]: print(repr(t), repr(d), b)
    elif name == "density_standard":
        clear(); wait(150)
        R.tap("标准 0.25m"); wait(2500)
        R.shot("p2-phone-density-standard.png")
        save_log("baseline_density_standard.log")
        for t,d,b in R.dump()[:12]: print(repr(t), repr(d), b)
    elif name == "density_ultra":
        clear(); wait(150)
        R.tap("超密 0.08m"); wait(2500)
        save_log("baseline_density_ultra.log")
        R.tap("关闭"); wait(500)
    elif name == "texts":
        for t,d,b in R.dump()[:30]: print(repr(t), repr(d), b)
    else:
        print("unknown", name)

if __name__ == "__main__":
    scenario(sys.argv[1])

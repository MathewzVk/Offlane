import re, subprocess, sys, time, os
ADB = os.path.expanduser("~/AppData/Local/Android/sdk/platform-tools/adb.exe")
env = dict(os.environ, MSYS_NO_PATHCONV="1", ANDROID_SERIAL=os.environ.get("ANDROID_SERIAL", "emulator-5554"))

def sh(*a):
    return subprocess.run([ADB, *a], capture_output=True, text=True, env=env).stdout

def dump():
    sh("shell", "uiautomator", "dump", "/sdcard/ui.xml")
    return sh("exec-out", "cat", "/sdcard/ui.xml")

def find(text, xml):
    for m in re.finditer(r'<node [^>]*?(?:text|content-desc)="([^"]*)"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', xml):
        if text.lower() in m.group(1).lower().replace("&#10;", " "):
            x1, y1, x2, y2 = map(int, m.groups()[1:])
            return (x1 + x2) // 2, (y1 + y2) // 2, m.group(1)
    return None

def tap(text, tries=15, wait=1.5, swipe=False):
    for _ in range(tries):
        xml = dump()
        hit = find(text, xml)
        if hit:
            sh("shell", "input", "tap", str(hit[0]), str(hit[1]))
            print("tapped", repr(hit[2][:50]))
            return True
        if swipe:
            sh("shell", "input", "swipe", "540", "1700", "540", "700", "300")
        time.sleep(wait)
    print("NOT FOUND", text)
    return False

def shot(path):
    data = subprocess.run([ADB, "exec-out", "screencap", "-p"], capture_output=True, env=env).stdout
    open(path, "wb").write(data)

def texts():
    xml = dump()
    return [m for m in re.findall(r'(?:text|content-desc)="([^"]+)"', xml) if m.strip()]

if __name__ == "__main__":
    cmd = sys.argv[1]
    if cmd == "tap":
        tap(sys.argv[2], swipe=len(sys.argv) > 3)
    elif cmd == "shot":
        shot(sys.argv[2])
    elif cmd == "texts":
        print(texts())

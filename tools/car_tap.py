"""للفحص بـCI: يدوّر أيقونة دربك بنافذة كاربلاي (يسار الشاشة) ويضغطها."""
import glob, subprocess, sys
import cv2

shot = cv2.imread(sys.argv[1])
icon = cv2.imread(max(glob.glob("App/Assets.xcassets/AppIcon.appiconset/*.png"), key=len))
side = icon.shape[0]
icon = icon[side // 6:-side // 6, side // 6:-side // 6]
k = shot.shape[1] / float(subprocess.run(["osascript", "-e", 'tell application "Finder" to get item 3 of (get bounds of window of desktop)'], capture_output=True, text=True).stdout or shot.shape[1])
best = (0, 0, 0)
left = shot  # كل الشاشة
for w in range(18, 110, 2):
    r = cv2.matchTemplate(left, cv2.resize(icon, (w, w), interpolation=cv2.INTER_AREA), cv2.TM_CCOEFF_NORMED)
    _, v, _, p = cv2.minMaxLoc(r)
    if v > best[0]:
        best = (v, p[0] + w / 2, p[1] + w / 2)
print("icon", best, "scale", k)
if best[0] > 0.6:
    subprocess.run(["cliclick", f"c:{int(best[1] / k)},{int(best[2] / k)}"])

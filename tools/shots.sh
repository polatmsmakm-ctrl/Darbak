#!/bin/bash
# صور من المحاكي لفحص الشكل. $1 = رقم الجهاز، $2 = المجلد
ID=$1; OUT=$2; APP=com.rashid.darbak
shot() { # الاسم، الانتظار، ثم متغيرات DARBAK_
  local name=$1 wait=$2; shift 2
  xcrun simctl terminate $ID $APP 2>/dev/null
  env "${@/#/SIMCTL_CHILD_}" xcrun simctl launch $ID $APP > /dev/null
  sleep $wait
  xcrun simctl io $ID screenshot --type=jpeg "$OUT/$name.jpg" > /dev/null 2>&1
}
A="الشويخ الصناعية"; B="الفحيحيل"
xcrun simctl ui $ID appearance light
shot warmup 25 DARBAK_DEMO=home
shot 1-home 14 DARBAK_DEMO=home
shot 2-place 14 DARBAK_DEMO=place "DARBAK_TO=السالمية"
shot 3-route 16 DARBAK_DEMO=route "DARBAK_FROM=$A" "DARBAK_TO=$B"
shot 4-nav-far 18 DARBAK_DEMO=nav "DARBAK_FROM=$A" "DARBAK_TO=$B" DARBAK_AT=1000
shot 5-nav-exit 18 DARBAK_DEMO=nav "DARBAK_FROM=$A" "DARBAK_TO=$B" DARBAK_AT=2030
shot 6-nav-bridge 18 DARBAK_DEMO=nav "DARBAK_FROM=$A" "DARBAK_TO=$B" DARBAK_AT=2200
shot 7-nav-fork2 18 DARBAK_DEMO=nav "DARBAK_FROM=$A" "DARBAK_TO=$B" DARBAK_AT=2620
xcrun simctl ui $ID appearance dark
shot 8-dark 18 DARBAK_DEMO=nav "DARBAK_FROM=$A" "DARBAK_TO=$B" DARBAK_AT=2030
rm -f "$OUT/warmup.jpg"; ls -l "$OUT"
xcrun simctl ui $ID appearance light
shot 9-search 16 DARBAK_DEMO=home DARBAK_SHEET=search "DARBAK_QUERY=الجابرية ق7 ش3"
shot 9b-search 14 DARBAK_DEMO=home DARBAK_SHEET=search "DARBAK_QUERY=ستاربكس السالمية"
shot 2b-cafe 16 DARBAK_DEMO=place "DARBAK_TO=ستاربكس السالمية"
shot 10-settings 14 DARBAK_DEMO=home DARBAK_SHEET=settings
shot 11-steps 18 DARBAK_DEMO=route "DARBAK_FROM=$A" "DARBAK_TO=$B" DARBAK_SHEET=steps
J="الجابرية"; C="العاصمة مول"
shot 16-choices 16 DARBAK_DEMO=route "DARBAK_FROM=$J" "DARBAK_TO=$C"
shot 17-saved-map 14 DARBAK_DEMO=saved
shot 18-saved-list 14 DARBAK_DEMO=saved DARBAK_SHEET=saved
shot 19-marks 14 DARBAK_DEMO=place "DARBAK_TO=ستاربكس السالمية" DARBAK_SHEET=marks
shot 20-category 14 DARBAK_DEMO=category DARBAK_KIND=cafe
shot 21-satellite 24 DARBAK_DEMO=place "DARBAK_TO=مجمع 360" DARBAK_SHEET=satellite
shot 22-traffic 24 DARBAK_DEMO=home DARBAK_SHEET=traffic
shot 23-along 16 DARBAK_DEMO=route "DARBAK_FROM=$A" "DARBAK_TO=$B" DARBAK_SHEET=along
shot 24-dark-map 14 DARBAK_DEMO=home
# رحلة بمحطة بالنص، مسرّعة
rm -f "$(xcrun simctl get_app_container $ID $APP data)/Documents/nav.log"
shot 25-trip 75 DARBAK_DEMO=trip "DARBAK_FROM=$J" "DARBAK_STOP=جمعية السرة" "DARBAK_TO=مجمع 360"
cp "$(xcrun simctl get_app_container $ID $APP data)/Documents/nav.log" "$OUT/trip.log"; cat "$OUT/trip.log"
shot 26-limits 16 DARBAK_DEMO=zoom "DARBAK_TO=29.2885, 48.0730" DARBAK_ZOOM=14.3
shot 27-report 14 DARBAK_DEMO=home DARBAK_SHEET=report
shot 40-practice 18 DARBAK_DEMO=route "DARBAK_FROM=$A" "DARBAK_TO=$B" DARBAK_SHEET=practice
shot 41-depart 14 DARBAK_DEMO=place "DARBAK_TO=السالمية" DARBAK_SHEET=depart
shot 42-share 20 DARBAK_DEMO=nav "DARBAK_FROM=$A" "DARBAK_TO=$B" DARBAK_AT=1000 DARBAK_SHEET=share
shot 43-lanes 18 DARBAK_DEMO=nav "DARBAK_FROM=$A" "DARBAK_TO=$B" DARBAK_AT=9700
shot 30-radar-settings 14 DARBAK_DEMO=home DARBAK_SHEET=radar
shot 31-stats 14 DARBAK_DEMO=stats DARBAK_SHEET=trips
shot 32-hud 22 DARBAK_DEMO=nav "DARBAK_FROM=$A" "DARBAK_TO=$B" DARBAK_AT=2030 DARBAK_HUD=1
shot 33-near-search 14 DARBAK_DEMO=home DARBAK_SHEET=search "DARBAK_QUERY=كاريبو"
shot 34-english 14 DARBAK_DEMO=home DARBAK_SHEET=search "DARBAK_QUERY=starbucks salmiya"
shot 35-names 16 DARBAK_DEMO=zoom "DARBAK_TO=29.3390, 48.0700" DARBAK_ZOOM=16.4
# الجزيرة وشاشة القفل
shot 36-nav 24 DARBAK_DEMO=trip "DARBAK_FROM=$A" "DARBAK_TO=$B"
xcrun simctl launch $ID com.apple.Preferences > /dev/null; sleep 5
xcrun simctl io $ID screenshot --type=jpeg "$OUT/37-island.jpg" > /dev/null 2>&1
open -a Simulator; sleep 5
osascript -e 'tell application "System Events" to tell process "Simulator" to click menu item "Lock" of menu "Device" of menu bar 1' 2>&1 || true
sleep 4; xcrun simctl io $ID screenshot --type=jpeg "$OUT/38-lock.jpg" > /dev/null 2>&1
osascript -e 'tell application "System Events" to tell process "Simulator" to click menu item "Home" of menu "Device" of menu bar 1' 2>&1 || true; sleep 3
# وضع السواقة: بدون وجهة، ونمر على رادار وإحنا فوق الحد
rm -f "$(xcrun simctl get_app_container $ID $APP data)/Documents/nav.log"
xcrun simctl privacy $ID grant location $APP
xcrun simctl location $ID set "$(head -1 tools/radar_drive.txt)"
shot 28-drive 12 DARBAK_DEMO=free
xcrun simctl location $ID start --speed=36 --interval=1 - < tools/radar_drive.txt
sleep 22; xcrun simctl io $ID screenshot --type=jpeg "$OUT/29-radar.jpg" > /dev/null 2>&1
for i in 1 2 3 4 5 6; do sleep 4; xcrun simctl io $ID screenshot --type=jpeg "$OUT/29-after-$i.jpg" > /dev/null 2>&1; done; xcrun simctl location $ID clear
cp "$(xcrun simctl get_app_container $ID $APP data)/Documents/nav.log" "$OUT/free.log"; cat "$OUT/free.log"
# سواقة حقيقية بالـGPS: السايق يفوّت المخرج، ولازم التطبيق يغيّر الطريق
xcrun simctl privacy $ID grant location $APP
xcrun simctl location $ID set "$(head -1 tools/missed_exit.txt)"
rm -f "$(xcrun simctl get_app_container $ID $APP data)/Documents/nav.log"
shot 12-drive 14 DARBAK_DEMO=drive "DARBAK_TO=$B"
xcrun simctl location $ID start --speed=24 --interval=1 - < tools/missed_exit.txt
sleep 34; xcrun simctl io $ID screenshot --type=jpeg "$OUT/13-before-exit.jpg" > /dev/null 2>&1
sleep 22; xcrun simctl io $ID screenshot --type=jpeg "$OUT/14-after-missed.jpg" > /dev/null 2>&1
sleep 40; xcrun simctl io $ID screenshot --type=jpeg "$OUT/15-later.jpg" > /dev/null 2>&1
cp "$(xcrun simctl get_app_container $ID $APP data)/Documents/nav.log" "$OUT/nav.log"; cat "$OUT/nav.log"

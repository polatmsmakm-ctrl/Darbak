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

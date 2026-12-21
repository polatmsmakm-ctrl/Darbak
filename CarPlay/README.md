# كاربلاي
1. **بدون موافقة:** لما يتصل كاربلاي والتطبيق مفتوح تبدأ السواقة الحرة بروحها.  اللفة القادمة والرادار يطلعون على لوحة كاربلاي كنشاط مباشر (iOS 26 وفوق).
2. **الخريطة الكاملة على شاشة السيارة:** الكود جاهز في `App/CarPlay.swift`، بس أبل لازم توافق على صلاحية `com.apple.developer.carplay-maps`:
   - ادخل https://developer.apple.com/carplay بحساب المطوّر المدفوع واطلب Navigation app.
   - بعد الموافقة فعّل CarPlay على App ID حق التطبيق، وسوّ Provisioning Profile جديد.
   - وقّع الـIPA بهالبروفايل مع ملف `CarPlay.entitlements`.
لا تحط الصلاحية بالـIPA قبل الموافقة لأن التثبيت يفشل.

## نص الطلب (انسخه بالنموذج)
**App name:** Darbak
**Bundle ID:** com.rashid.darbak
**Category:** Navigation (turn-by-turn)
**Description:**
Darbak is a turn-by-turn navigation app for Kuwait. It works fully offline with an on-device road network and map built from OpenStreetMap. Its focus is complex highway interchanges: before every fork, ramp and bridge it shows the exact branch and lane to take, with spoken Arabic guidance. It also shows speed limits and speed-camera alerts. In CarPlay it will use CPMapTemplate with a full navigation session (upcoming maneuvers, lane guidance, travel estimates and navigation alerts), plus list and search templates for saved places and destinations. The CarPlay screens are ready and tested in the CarPlay simulator.

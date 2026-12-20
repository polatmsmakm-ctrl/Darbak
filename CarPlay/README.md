# كاربلاي
1. **بدون موافقة:** اللفة القادمة والرادار يطلعون على لوحة كاربلاي كنشاط مباشر (iOS 26 وفوق).
2. **الخريطة الكاملة على شاشة السيارة:** الكود جاهز في `App/CarPlay.swift`، بس أبل لازم توافق على صلاحية `com.apple.developer.carplay-maps`:
   - ادخل https://developer.apple.com/carplay بحساب المطوّر المدفوع واطلب Navigation app.
   - بعد الموافقة فعّل CarPlay على App ID حق التطبيق، وسوّ Provisioning Profile جديد.
   - وقّع الـIPA بهالبروفايل مع ملف `CarPlay.entitlements`.
لا تحط الصلاحية بالـIPA قبل الموافقة لأن التثبيت يفشل.

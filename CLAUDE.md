# دربك — ملاحظات للمطوّر
- SwiftUI iOS 17 + MapLibre Native، المشروع يتولّد بـ XcodeGen من `project.yml`. لا تغيّر bundle ID.
- `Core/`: محرك المسار والمفارق والبحث (Foundation فقط، يشتغل على لينكس). افحصه بـ `swift test` وبـ `darbak-cli <بيانات> sweep 500`.
- `Guide.swift` يقرر الأوامر: `keepStraight` صامت (عرض فقط)، `fork`/`exit` مع صوت. الفروع دايماً مرتبة من اليسار لليمين.
- `tools/build_data.py` يستخرج `kuwait.graph` و`places.tsv` من OpenStreetMap وينشرها workflow `Map data` في فرع `ci-data`. لا تحفظها في main.
- `tools/make_style.py` يولّد `style-light.json` و`style-dark.json`. عدّل السكربت، مو الـJSON.
- الصور وسجل السواقة التجريبية في فرع `ci-shots`، والـIPA في `ipa-build`.
- لازم يبقى زر نسب المصدر (OpenStreetMap) ظاهر على الخريطة.
- `Hazard.swift`: الرادارات والمطبات والسواقة الحرة (`FreeDriver`). المصدر OpenStreetMap وبلاغات المستخدم فقط؛ لا تضف قواعد بيانات تطبيقات ثانية مثل Radarbot.
- الخريطة الأساسية بدون نت: workflow `Offline basemap` يبني `kuwait.pmtiles` والخطوط في فرع `ci-basemap`.

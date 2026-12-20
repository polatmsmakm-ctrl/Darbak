"""ينظّف أماكن Overture ويدمجها مع أماكن OpenStreetMap بدون تكرار."""
import collections
import json
import math
import re

# أسماء لازم تنعرف بالعربي والإنجليزي حتى لو كتابتها ما تتشابه
ALIASES = [("kfc", "كنتاكي كي اف سي دجاج"), ("pizza hut", "بيتزا هت"), ("subway", "صب واي صبواي"), ("popeyes", "بوبايز"), ("zara", "زارا"), ("ikea", "ايكيا"),
           ("lulu", "لولو"), ("h&m", "اتش اند ام"), ("starbucks", "ستاربكس"), ("caribou", "كاريبو"), ("mcdonald", "ماكدونالدز ماك"), ("hardee", "هارديز"),
           ("burger king", "برجر كنج برغر كنغ"), ("costa", "كوستا"), ("dunkin", "دانكن دنكن"), ("tim hortons", "تيم هورتنز"), ("pret", "بريت"), ("papa john", "بابا جونز"),
           ("domino", "دومينوز"), ("little caesars", "ليتل سيزرز"), ("texas chicken", "تكساس تشيكن"), ("jollibee", "جوليبي"), ("shake shack", "شيك شاك"), ("five guys", "فايف قايز"),
           ("cheesecake factory", "تشيز كيك فاكتوري"), ("pf chang", "بي اف تشانغ"), ("chili's", "تشيليز"), ("x-cite", "اكسايت الغانم"), ("xcite", "اكسايت الغانم"), ("eureka", "يوريكا"),
           ("best al", "بيست اليوسفي"), ("jarir", "جرير مكتبة"), ("carrefour", "كارفور"), ("the sultan center", "مركز سلطان"), ("sultan center", "مركز سلطان"), ("city centre", "سيتي سنتر"),
           ("zain", "زين"), ("ooredoo", "اوريدو"), ("stc", "اس تي سي"), ("nbk", "بنك الكويت الوطني الوطني"), ("national bank of kuwait", "بنك الكويت الوطني الوطني"), ("kfh", "بيت التمويل الكويتي بيتك"),
           ("kuwait finance house", "بيت التمويل الكويتي بيتك"), ("gulf bank", "بنك الخليج"), ("burgan bank", "بنك برقان"), ("boubyan", "بنك بوبيان"), ("warba bank", "بنك وربة"),
           ("pick", "بيك بك"), ("second cup", "سكند كب"), ("cinnabon", "سينابون"), ("krispy kreme", "كرسبي كريم"), ("baskin", "باسكن روبنز"), ("nando", "ناندوز"), ("johnny rockets", "جوني روكتس"),
           ("arabica", "ارابيكا عربيكا"), ("% arabica", "ارابيكا"), ("avenues", "الافنيوز"), ("al kout", "الكوت"), ("marina mall", "مارينا مول"), ("360 mall", "مجمع 360"), ("sephora", "سيفورا"),
           ("boots", "بوتس"), ("ace", "ايس"), ("decathlon", "ديكاتلون"), ("miniso", "مينيسو"), ("max", "ماكس"), ("centrepoint", "سنتربوينت"), ("aramex", "ارامكس"), ("dhl", "دي اتش ال")]

FOOD = {"restaurant", "casual_eatery", "food_and_drink"}


def kind_of(tx, name):
    """تصنيف Overture -> تصنيفنا. None = نتجاهله."""
    if not tx:
        return None
    h, p = tx.get("hierarchy") or [], tx.get("primary") or ""
    top, sub = (h + ["", ""])[:2]
    if p in ("coffee_shop", "cafe", "dessert_shop", "ice_cream_shop", "frozen_yogurt_shop", "smoothie_juice_bar", "tea_room") or sub == "non_alcoholic_beverage_venue":
        return "cafe"
    if p == "bakery" or p == "candy_store" or p == "chocolatier":
        return "cafe"
    if top == "food_and_drink":
        return "restaurant"
    if p in ("grocery_store", "convenience_store", "supermarket", "produce_store", "butcher_shop") or sub in ("food_and_beverage_store", "convenience_store"):
        return "market"
    if sub in ("shopping_mall", "department_store"):
        return "mall"
    if p == "pharmacy":
        return "pharmacy"
    if p == "gas_station":
        return "fuel"
    if sub in ("vehicle_dealer", "vehicle_service") or p in ("auto_parts_store", "automotive_repair", "tire_dealer_and_repair", "car_rental_service"):
        return "car"
    if top == "shopping":
        return "shop"
    if sub == "hospital":
        return "hospital"
    if top == "health_care":
        return "clinic"
    if p == "muslim_place_of_worship":
        return "mosque"
    if sub == "place_of_worship":
        return "place"
    if p in ("college_university", "campus_building"):
        return "university"
    if top == "education":
        return "school"
    if p in ("bank", "bank_or_credit_union", "currency_exchange", "atm"):
        return "bank"
    if p in ("police_station", "fire_station") or sub == "public_safety_service":
        return "police"
    if sub == "government_office" or p in ("embassy", "courthouse"):
        return "gov"
    if sub == "hotel" or p == "lodging":
        return "hotel"
    if sub == "park":
        return "park"
    if sub == "sport_or_fitness_facility" or p in ("stadium_arena", "soccer_field", "gym"):
        return "sport"
    if p == "beach":
        return "beach"
    if p == "parking":
        return "parking"
    if top == "arts_and_entertainment":
        return "fun"
    if top == "lifestyle_services":
        return "shop"
    if top in ("services_and_business", "community_and_government", "travel_and_transportation"):
        return "place"
    return None


PRIVATE = re.compile(r"\b(my|our|home|house|villa|room|chalet|diwan\w*)\b|بيتنا|^بيت |ديوان|منزل|قصر |شاليه|فيلا|مزرعة|جاخور|استراحة|اسطبل", re.I)
JUNK = re.compile(r"for sale|for rent|offers?\b|online|للبيع|للإيجار|للايجار|عروض|اونلاين|أونلاين|instagram|@|#|https?:|www\.|\bads?\b|اعلان|مطلوب", re.I)
COOP = re.compile(r"co-?op\b|cooperative|تعاوني", re.I)


def norm(s):
    s = re.sub(r"[\u064b-\u065f\u0670\u0640]", "", s.lower())
    s = re.sub("[أإآ]", "ا", s).replace("ة", "ه").replace("ى", "ي")
    s = re.sub(r"[^\w\s]", " ", s)
    s = re.sub(r"\b(ال|al|el|the|kuwait|الكويت|co|restaurant|cafe|مطعم|مقهي)\b", " ", s)
    return " ".join(w[2:] if w.startswith("ال") and len(w) > 4 else w for w in s.split())


MAP = {**dict.fromkeys("بپpb", "b"), **dict.fromkeys("تطt", "t"), **dict.fromkeys("جغgj", "j"), **dict.fromkeys("كقkqc", "k"), **dict.fromkeys("فڤfv", "f"),
       **dict.fromkeys("دضذd", "d"), **dict.fromkeys("سصزظثsz", "s"), "ش": "$", "خ": "x", "ر": "r", "r": "r", "ل": "l", "l": "l", "م": "m", "m": "m", "ن": "n", "n": "n"}


def skeleton(s):
    s = norm(s).replace("تش", "ش").replace("ch", "ش").replace("sh", "ش").replace("kh", "خ").replace("ph", "f").replace("x", "ks")
    s = re.sub(r"c(?=[eiy])", "s", s)
    return re.sub(r"(.)\1+", r"\1", "".join(MAP.get(c, "") for c in s))


def alias(text):
    t, out = text.lower(), []
    for k, a in ALIASES:
        if re.search(r"(?<!\w)" + re.escape(k), t):
            out.append(a)
    return " ".join(out)


def load(path, stats):
    raw, pts = [], collections.Counter()
    for line in open(path, encoding="utf-8"):
        f = json.loads(line)
        raw.append(f)
        pts[tuple(f["geometry"]["coordinates"])] += 1
    out = []
    for f in raw:
        p, (lo, la) = f["properties"], f["geometry"]["coordinates"]
        src, conf = p["sources"][0]["dataset"], p.get("confidence") or 0
        nm = re.sub(r"\s+", " ", (p.get("names") or {}).get("primary") or "").strip()
        common = {x[0]: x[1] for x in (p["names"].get("common") or [])} if isinstance(p["names"].get("common"), list) else (p["names"].get("common") or {})
        ar, en = common.get("ar"), common.get("en")
        if ar:
            nm, en = ar, en or (nm if nm != ar else "")
        reason = None
        kd = kind_of(p.get("taxonomy"), nm)
        if p.get("operating_status") in ("permanently_closed", "temporarily_closed"):
            reason = "closed"
        elif any((a.get("country") or "KW") != "KW" for a in p.get("addresses") or []):
            reason = "abroad"
        elif len(nm) < 2 or len(nm) > 70 or JUNK.search(nm):
            reason = "junk_name"
        elif pts[(lo, la)] > 14 and src == "meta":
            reason = "stacked_point"   # موقع عام مو حقيقي
        elif kd is None:
            reason = "no_kind"
        elif conf < (0.45 if kd in ("restaurant", "cafe", "market", "pharmacy", "mall", "hospital", "fuel", "bank") else 0.6):
            reason = "low_confidence"
        elif kd in ("place", "hotel", "park", "beach", "fun", "gov", "sport", "school") and PRIVATE.search(nm):
            reason = "private"
        elif kd == "place" and conf < 0.77:
            reason = "low_confidence"
        if reason:
            stats["drop_" + reason] += 1
            continue
        out.append((nm, en or "", kd, la, lo, round(min(9, conf * 9))))
    return out


def merge(osm_rows, extra, stats):
    """osm_rows: (اسم، إنجليزي، تصنيف، lat, lon, وزن). يرجع القائمة المدموجة."""
    grid = collections.defaultdict(list)

    def cell(la, lo):
        return round(la / 0.002), round(lo / 0.002)

    def near(la, lo):
        a, b = cell(la, lo)
        for i in (-1, 0, 1):
            for j in (-1, 0, 1):
                yield from grid[(a + i, b + j)]

    def meters(a, b):
        return math.hypot((a[0] - b[0]) * 111195, (a[1] - b[1]) * 96900)

    out = []

    def add(r, check):
        nm, en, kd, la, lo, w = r
        keys = {norm(nm), norm(en)} - {""}
        sk = {skeleton(nm), skeleton(en)} - {""}
        if check:
            for o, okeys, osk in near(la, lo):
                d = meters((la, lo), (o[3], o[4]))
                if d > 170:
                    continue
                same = bool(keys & okeys) or any(len(x) > 4 and len(y) > 4 and (x in y or y in x) for x in keys for y in okeys)
                same = same or (d < 110 and any(len(x) >= 4 and x in osk for x in sk))
                if same and o[2] not in ("street", "area", "block"):
                    stats["duplicates"] += 1
                    return
        out.append(r)
        grid[cell(la, lo)].append((r, keys, sk))

    for r in osm_rows:
        add(r, False)
    for r in sorted(extra, key=lambda x: -x[5]):
        add(r, True)
    return out

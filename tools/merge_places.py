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


def phone(v):
    d = re.sub(r"\D", "", re.split(r"[;,/]", v or "")[0])
    d = d[5:] if d.startswith("00965") else d[3:] if d.startswith("965") and len(d) == 11 else d
    return "+965" + d if len(d) == 8 else d if len(d) == 7 and d.startswith("1") else ""


def link(v):
    v = (v or "").split(";")[0].strip()
    return v if re.match(r"https?://[\w.-]+\.\w+[^\s]*$", v, re.I) and len(v) < 140 else ""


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
        ph = next((x for x in map(phone, p.get("phones") or []) if x), "")
        ln = next((x for x in map(link, (p.get("websites") or []) + (p.get("socials") or [])) if x), "")
        where = " ".join((a.get("freeform") or "") for a in p.get("addresses") or [])
        exact = bool(ph) and (any(c.isdigit() for c in where) or bool(p.get("websites")))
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
        elif kd in ("place", "hotel", "park", "beach", "fun", "gov", "sport", "school") and PRIVATE.search(nm):
            reason = "private"
        elif conf >= 0.28 and exact and kd != "beach":
            pass  # ثقة أقل، بس عنده هاتف وعنوان أو موقع: نبقيه ويطلع آخر النتائج
        elif conf < (0.45 if kd in ("restaurant", "cafe", "market", "pharmacy", "mall", "hospital", "fuel", "bank") else 0.6):
            reason = "low_confidence"
        elif kd == "place" and conf < 0.77:
            reason = "low_confidence"
        if reason:
            stats["drop_" + reason] += 1
            continue
        out.append((nm, en or "", kd, la, lo, round(min(9, conf * 9)), (ph, ln, "")))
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
        nm, en, kd, la, lo, w, info = r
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
                    # نكمّل الناقص من النسخة الثانية
                    o[6] = tuple(a or b for a, b in zip(o[6], info))
                    if o[5] <= 1:
                        o[0], o[1], o[5] = nm, en, w
                    elif o[2] == "place" and kd != "place":
                        o[2] = kd
                    if not o[1] and skeleton(nm) == skeleton(o[0]) and norm(nm) != norm(o[0]):
                        o[1] = nm
                    return
        r = list(r)
        out.append(r)
        grid[cell(la, lo)].append((r, keys, sk))

    for r in osm_rows:
        add(r, False)

    # معلم معروف (مجمع، مستشفى، سوق) ومكانه بالخريطة غير: النسخة البعيدة غلط
    def words(*s):
        return {"مجمع" if w in ("mall", "مول", "complex", "مجمّع") else "مستشفي" if w == "hospital" else "سوق" if w in ("souq", "souk", "market") else w
                for x in s for w in re.findall(r"\d+|[^\W\d]+", norm(x))} - {""}

    marks = [(words(r[0], r[1]), r) for r in osm_rows if r[2] in ("mall", "hospital", "airport") or r[0].startswith("سوق")]

    def misplaced(r):
        if r[2] not in ("mall", "hospital", "shop", "place", "fun") or r[5] >= 8:
            return False
        w = words(r[0])
        if len(w) < 2 or not w & {"مجمع", "مستشفي", "سوق"}:
            return False
        same = [o for k, o in marks if w <= k]
        return bool(same) and all(meters((r[3], r[4]), (o[3], o[4])) > 700 for o in same)

    before = len(extra)
    extra = [r for r in extra if not misplaced(r)]
    stats["drop_misplaced"] = before - len(extra)
    for r in sorted(extra, key=lambda x: (-x[5], not x[6][2])):
        add(r, True)
    return out


ATP_KIND = {"cafe": "cafe", "ice_cream": "cafe", "bakery": "cafe", "fast_food": "restaurant", "restaurant": "restaurant", "bank": "bank", "atm": "bank", "money_transfer": "bank",
            "car": "car", "car_repair": "car", "tyres": "car", "car_rental": "car", "motorcycle": "car", "truck": "car", "fuel": "fuel", "pharmacy": "pharmacy",
            "supermarket": "market", "convenience": "market", "hotel": "hotel", "fitness_centre": "sport", "library": "place", "post_depot": "place"}


def load_atp(path, stats):
    """فروع من مواقع الشركات نفسها (All The Places، رخصة CC0): أدق مصدر للفروع وأوقات الدوام."""
    out = []
    for line in open(path, encoding="utf-8"):
        f = json.loads(line)
        p, (lo, la) = f["properties"], f["geometry"]["coordinates"][:2]
        if p.get("addr:country") not in ("KW", None) or not (p.get("brand") or p.get("phone")):
            continue
        nm = p.get("name:ar") or p.get("brand:ar") or p.get("name") or p.get("brand")
        if not nm or JUNK.search(nm):
            continue
        tag = next((p[k] for k in ("amenity", "shop", "tourism", "leisure") if p.get(k)), "")
        kd = ATP_KIND.get(tag) or ("shop" if p.get("shop") else "place")
        br = re.sub(r"\s+", " ", p.get("branch") or "").strip()
        if tag == "atm":
            nm = f"صراف آلي {nm}"
        elif br and len(br) < 34 and norm(br) and norm(br) not in norm(nm) and norm(nm) not in norm(br) and skeleton(br) != skeleton(nm) and "#" not in br:
            nm = f"{nm} - {br}"
        en = p.get("brand") if p.get("brand") and norm(p["brand"]) not in norm(nm) else (p.get("name:en") or "")
        oh = (p.get("opening_hours") or "").replace("\t", " ")
        out.append((nm, en, kd, la, lo, 9, (phone(p.get("phone")), link(p.get("website")), oh if len(oh) < 200 else "")))
    stats["atp_kept"] = len(out)
    return out

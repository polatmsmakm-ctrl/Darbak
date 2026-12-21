"""يحوّل بيانات OpenStreetMap للكويت إلى شبكة طرق مدمجة (kuwait.graph) وفهرس بحث (places.tsv).

python3 tools/build_data.py kuwait.osm.pbf App/Resources [--no-clip]
"""
import collections
import json
import math
import os
import re
import struct
import sys
from array import array

import numpy as np
import osmium
import merge_places as mp
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import connected_components

COMMON = json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "common_names.json"), encoding="utf-8"))

CLASSES = ["motorway", "trunk", "primary", "secondary", "tertiary",
           "unclassified", "residential", "living_street", "service", "road"]
SPEED = {"motorway": 95, "trunk": 80, "primary": 60, "secondary": 50, "tertiary": 42,
         "unclassified": 36, "residential": 28, "living_street": 14, "service": 16, "road": 28}
LINK_SPEED = {"motorway": 55, "trunk": 48, "primary": 40, "secondary": 36, "tertiary": 32}

F_FWD, F_BWD, F_LINK, F_BRIDGE, F_TUNNEL, F_ROUND, F_PRIVATE = 1, 2, 4, 8, 16, 32, 64
BLOCKING = {"bollard", "block", "jersey_barrier", "concrete", "debris", "wall", "fence"}


def hav(a, b):
    la1, lo1, la2, lo2 = map(math.radians, (a[0], a[1], b[0], b[1]))
    h = math.sin((la2 - la1) / 2) ** 2 + math.cos(la1) * math.cos(la2) * math.sin((lo2 - lo1) / 2) ** 2
    return 12742000 * math.asin(math.sqrt(h))


def access_of(t):
    for k in ("motorcar", "motor_vehicle", "vehicle", "access"):
        v = t.get(k)
        if v:
            if v in ("no", "agricultural", "forestry", "emergency", "bus", "psv"):
                return "no"
            if v in ("private", "customers", "delivery", "destination", "permit"):
                return "private"
            return "yes"
    return "yes"


def parse_speed(v):
    m = re.match(r"^\s*(\d+)", v or "")
    if not m:
        return None
    s = int(m.group(1))
    if "mph" in v:
        s = int(s * 1.609)
    return s if 10 <= s <= 140 else None


def road_info(t):
    hw = t.get("highway")
    if not hw:
        return None
    link = hw.endswith("_link")
    base = hw[:-5] if link else hw
    if base not in CLASSES or t.get("area") == "yes":
        return None
    if base == "service" and t.get("service") in ("parking_aisle", "driveway", "drive-through", "emergency_access"):
        return None
    acc = access_of(t)
    if acc == "no":
        return None
    flags = 0
    ow = t.get("oneway", "")
    rnd = t.get("junction") in ("roundabout", "circular")
    if ow in ("yes", "true", "1"):
        flags |= F_FWD
    elif ow in ("-1", "reverse"):
        flags |= F_BWD
    elif ow in ("no", "false", "0"):
        flags |= F_FWD | F_BWD
    elif rnd or base == "motorway":
        flags |= F_FWD
    else:
        flags |= F_FWD | F_BWD
    if link:
        flags |= F_LINK
    if t.get("bridge", "no") != "no":
        flags |= F_BRIDGE
    if t.get("tunnel", "no") != "no":
        flags |= F_TUNNEL
    if rnd:
        flags |= F_ROUND
    if acc == "private":
        flags |= F_PRIVATE
    sp = LINK_SPEED.get(base, 30) if link else SPEED[base]
    ms = parse_speed(t.get("maxspeed"))
    if ms:
        sp = min(round(ms * 0.88), 110) if not link else min(sp, ms)
    try:
        lanes = min(15, max(0, int(t.get("lanes", "0").split(";")[0])))
    except ValueError:
        lanes = 0
    one = not (flags & F_FWD and flags & F_BWD)
    tl_f = t.get("turn:lanes:forward") or (t.get("turn:lanes") if one and flags & F_FWD else "") or ""
    tl_b = t.get("turn:lanes:backward") or ""
    name = t.get("name:ar") or t.get("name") or ""
    name_en = t.get("name:en") or ""
    if name in COMMON:  # الاسم الدارج، والرسمي يبقى للبحث
        name_en = " ".join([name_en, t.get("alt_name:en") or "", name]).replace(";", " ")
        name = COMMON[name]
    dest = t.get("destination:ar") or t.get("destination") or t.get("destination:street") or ""
    return dict(cls=CLASSES.index(base), flags=flags, speed=sp, lanes=lanes, limit=min(ms or 0, 140), name=name,
                name_en=name_en, ref=t.get("ref") or "", dest=dest, tlf=tl_f, tlb=tl_b)


SIGNS = {"kuwait city": "مدينة الكويت", "city center": "وسط المدينة", "airport": "المطار", "kuwait airport": "المطار",
         "kuwait international airport": "المطار", "jahra": "الجهراء", "al jahra": "الجهراء", "salmiya": "السالمية",
         "sulaibiya": "الصليبية", "ahmadi": "الأحمدي", "fahaheel": "الفحيحيل", "shuwaikh": "الشويخ", "hawalli": "حولي",
         "farwaniya": "الفروانية", "saudi arabia": "السعودية", "iraq": "العراق", "safat": "الصفاة", "subiya": "الصبية",
         "salmi": "السالمي", "abdali": "العبدلي", "wafra": "الوفرة", "mina abdullah": "ميناء عبدالله", "doha": "الدوحة",
         "al qayrawan": "القيروان", "camping area": "منطقة المخيمات", "jaber al ahmed": "جابر الأحمد", "jaber al ahmed city": "جابر الأحمد",
         "marine science center": "المركز العلمي", "messila": "المسيلة", "daher": "الظهر", "rabya": "الرابية",
         "shuwaikh industrial area": "الشويخ الصناعية", "saad al abdullah city": "سعد العبدالله", "shaykh saad terminal": "مبنى الشيخ سعد",
         "west doha chalet": "شاليهات غرب الدوحة"}


def arabic_sign(dest, table):
    """لوحات الاتجاهات بالعربي: يترجم الأسماء الإنجليزية المعروفة ويشيل المكرر."""
    out = []
    for part in re.split(r"\s*[;/]\s*", dest):
        part = part.strip()
        if not part:
            continue
        if not re.search(r"[\u0600-\u06ff]", part):
            k = part.lower().replace("-", " ").strip()
            k2 = re.sub(r"^al ", "", k)
            part = SIGNS.get(k) or table.get(k) or SIGNS.get(k2) or table.get(k2) or part
        if part not in out:
            out.append(part)
    ar = [p for p in out if re.search(r"[\u0600-\u06ff]", p)]
    return "، ".join((ar or out)[:3])


class Poly:
    """حدود الكويت: نقطة داخل مضلع بالأشعة."""

    def __init__(self, rings):
        self.rings = [np.array(r) for r in rings]

    def contains(self, lat, lon):
        inside = False
        for r in self.rings:
            y, x = r[:, 0], r[:, 1]
            y2, x2 = np.roll(y, -1), np.roll(x, -1)
            c = (y > lat) != (y2 > lat)
            if c.any():
                xs = (x2[c] - x[c]) * (lat - y[c]) / (y2[c] - y[c]) + x[c]
                inside ^= bool((lon < xs).sum() % 2)
        return inside


def details(t):
    """هاتف، رابط، أوقات الدوام"""
    ph = t.get("phone") or t.get("contact:phone") or t.get("contact:mobile") or t.get("mobile") or ""
    ln = t.get("website") or t.get("contact:website") or t.get("contact:instagram") or t.get("url") or ""
    if ln and not ln.startswith("http"):
        insta = ln == t.get("contact:instagram") and "/" not in ln
        ln = "https://instagram.com/" + ln.strip("@ ") if insta else "https://" + ln
    return mp.phone(ph), mp.link(ln), (t.get("opening_hours") or "").replace("\t", " ").replace("\n", " ")


UNNAMED = {("amenity", "fuel"): "محطة بنزين", ("amenity", "atm"): "صراف آلي", ("amenity", "place_of_worship"): "مسجد", ("amenity", "police"): "نقطة شرطة",
           ("amenity", "pharmacy"): "صيدلية", ("amenity", "restaurant"): "مطعم", ("amenity", "fast_food"): "مطعم", ("amenity", "parking"): "مواقف سيارات",
           ("shop", "convenience"): "بقالة", ("shop", "supermarket"): "سوبرماركت", ("shop", "car_repair"): "كراج", ("shop", "hairdresser"): "صالون",
           ("amenity", "car_wash"): "مغسلة سيارات", ("amenity", "toilets"): "دورات مياه", ("leisure", "park"): "حديقة"}


def names(t, fallback, kind):
    """المناطق بالعربي دايماً. المحلات باسمها الأصلي كما هو مكتوب."""
    if kind in ("area", "block"):
        return t.get("name:ar") or t.get("name") or fallback, t.get("name:en") or ""
    return mp.original(t.get("name") or fallback, t.get("name:ar"), t.get("name:en"), t.get("alt_name"), t.get("brand"), t.get("brand:ar"), t.get("short_name"), t.get("old_name"))


# مواقع أعلنتها الإدارة العامة للمرور لكاميرات ذكية ترصد الهاتف والحزام والسرعة (الشارع والمنطقة فقط، فالنقطة تقريبية)
ANNOUNCED = [("الدائري الخامس", 29.3029, 47.9366), ("الدائري الخامس", 29.3045, 47.9855), ("الدائري الرابع", 29.3230, 48.0050),
             ("طريق الملك فهد", 29.2990, 48.0230), ("شارع محمد بن القاسم", 29.2990, 47.9330)]


def unnamed(t):
    """خدمات مرسومة بالخريطة بدون اسم: نعطيها اسم من نوعها ومشغّلها"""
    if t.get("access") in ("private", "no"):
        return None
    for (k, v), nm in UNNAMED.items():
        if t.get(k) == v:
            if v == "place_of_worship" and t.get("religion") not in (None, "muslim"):
                return None
            op = t.get("brand:ar") or t.get("brand") or t.get("operator:ar") or t.get("operator") or ""
            return f"{nm} {op}".strip()
    return None


def poi_kind(t):
    a, s = t.get("amenity"), t.get("shop")
    if t.get("place") in ("city", "town", "suburb", "neighbourhood", "village", "quarter", "island", "hamlet", "locality"):
        return "area"
    if t.get("place") in ("city_block", "block"):
        return "block"
    table = {"place_of_worship": "mosque", "fuel": "fuel", "hospital": "hospital", "clinic": "clinic",
             "doctors": "clinic", "dentist": "clinic", "pharmacy": "pharmacy", "restaurant": "restaurant",
             "fast_food": "restaurant", "food_court": "restaurant", "cafe": "cafe", "ice_cream": "cafe",
             "school": "school", "kindergarten": "school", "university": "university", "college": "university",
             "bank": "bank", "atm": "bank", "police": "police", "fire_station": "police",
             "parking": "parking", "car_wash": "car", "toilets": "place", "cinema": "fun", "theatre": "fun"}
    if a in table:
        return table[a]
    if s in ("mall", "department_store"):
        return "mall"
    if s in ("supermarket", "convenience", "grocery"):
        return "market"
    if s in ("car_repair", "car", "car_parts", "tyres"):
        return "car"
    if s:
        return "shop"
    if t.get("healthcare"):
        return "clinic"
    if t.get("tourism") in ("hotel", "motel", "apartment", "guest_house", "hostel"):
        return "hotel"
    if t.get("leisure") in ("park", "garden", "playground"):
        return "park"
    if t.get("leisure") in ("sports_centre", "stadium", "fitness_centre", "pitch"):
        return "sport"
    if t.get("natural") == "beach" or t.get("leisure") in ("beach_resort", "marina"):
        return "beach"
    if t.get("aeroway") in ("aerodrome", "terminal"):
        return "airport"
    if t.get("tourism") or t.get("historic"):
        return "fun"
    if t.get("office") in ("government",) or a in ("townhall", "courthouse", "embassy") or t.get("diplomatic"):
        return "gov"
    if a or t.get("office") or t.get("building") or t.get("landuse") in ("commercial", "retail", "industrial") or t.get("man_made") in ("tower",):
        return "place"
    return None


def main(src, out, clip=True, overture=None, atp=None):
    stats = collections.Counter()
    roads, usage, coords = [], collections.Counter(), {}
    blocked, places, areas, restr, rings = set(), [], [], [], []
    addr = collections.Counter()
    cams, camlim, bumps = {}, {}, []

    fp = osmium.FileProcessor(src).with_locations().with_areas()
    for o in fp:
        t = o.tags
        if o.is_node():
            if not len(t):
                continue
            if t.get("barrier") in BLOCKING:
                blocked.add(o.id)
            for k in t:
                if k.k.startswith("addr:"):
                    addr[k.k] += 1
            if t.get("highway") == "speed_camera" or (t.get("enforcement") == "maxspeed"):
                cams[o.id] = [o.location.lat, o.location.lon, parse_speed(t.get("maxspeed")) or 0]
            if t.get("traffic_calming") in ("bump", "hump", "table", "cushion", "mini_bumps", "rumble_strip", "dip"):
                bumps.append((o.location.lat, o.location.lon))
            nm = t.get("name") or t.get("name:ar") or t.get("name:en")
            auto = None if nm else unnamed(t)
            if nm or auto:
                kd = poi_kind(t)
                if kd:
                    places.append((*names(t, nm or auto, kd), kd, o.location.lat, o.location.lon, t.get("place") or ("auto" if auto else ""), details(t)))
        elif o.is_way():
            info = road_info(t)
            if not info:
                continue
            pts = []
            for n in o.nodes:
                if n.location.valid():
                    pts.append(n.ref)
                    coords[n.ref] = (n.location.lat, n.location.lon)
            if len(pts) < 2:
                continue
            roads.append((o.id, pts, info))
        elif o.is_relation():
            if t.get("type") == "enforcement" and t.get("maxspeed"):
                for m in o.members:
                    if m.role == "device" and m.type == "n":
                        camlim[m.ref] = parse_speed(t.get("maxspeed")) or 0
            if t.get("type") == "restriction":
                r = t.get("restriction:motorcar") or t.get("restriction") or ""
                if not (r.startswith("no_") or r.startswith("only_")) or "motorcar" in (t.get("except") or ""):
                    continue
                f = [m.ref for m in o.members if m.role == "from" and m.type == "w"]
                v = [m.ref for m in o.members if m.role == "via" and m.type == "n"]
                to = [m.ref for m in o.members if m.role == "to" and m.type == "w"]
                if len(v) == 1:
                    for a in f:
                        for b in to:
                            restr.append((a, v[0], b, 1 if r.startswith("only_") else 0))
        elif o.is_area():
            nm = t.get("name") or t.get("name:ar") or t.get("name:en")
            outer = []
            for ring in o.outer_rings():
                outer.append([(n.lat, n.lon) for n in ring])
            if not outer:
                continue
            if t.get("boundary") == "administrative" and t.get("admin_level") == "2" and \
                    (t.get("ISO3166-1") == "KW" or t.get("ISO3166-1:alpha2") == "KW" or t.get("name:en") == "Kuwait"):
                rings = outer
                continue
            auto = None if nm else unnamed(t)
            if not nm and not auto:
                continue
            big = max(outer, key=len)
            la = sum(p[0] for p in big) / len(big)
            lo = sum(p[1] for p in big) / len(big)
            if t.get("boundary") == "administrative" or t.get("place") in ("suburb", "neighbourhood", "town", "city", "quarter", "village"):
                lvl = int(t.get("admin_level") or 9) if (t.get("admin_level") or "9").isdigit() else 9
                stats[f"admin{lvl}"] += 1
                if lvl >= 6:
                    areas.append((t.get("name:ar") or nm, Poly(outer), lvl))
                    places.append((t.get("name:ar") or nm, t.get("name:en") or "", "area", la, lo, "suburb", ("", "", "")))
                continue
            kd = poi_kind(t)
            if kd:
                places.append((*names(t, nm or auto, kd), kd, la, lo, "auto" if auto else "", details(t)))

    border = Poly(rings) if rings else None
    stats["border_rings"] = len(rings)
    if clip and not border:
        raise SystemExit("ما لقيت حدود الكويت في الملف")
    if clip:
        roads = [r for r in roads if border.contains(*coords[r[1][len(r[1]) // 2]])]
        places = [p for p in places if border.contains(p[3], p[4])]
    stats["ways"] = len(roads)

    # اسم القطعة مع منطقتها: "قطعة 7" -> "الجابرية - قطعة 7"
    parents = sorted([a for a in areas if "قطعة" not in a[0]], key=lambda a: -a[2])
    nodes_sub = [(p[0], p[3], p[4]) for p in places if p[2] == "area" and p[5] in ("suburb", "town", "city", "village", "quarter") and "قطعة" not in p[0]]

    def full_block(nm, la, lo):
        if not re.match(r"^\s*قطعة", nm):
            return nm
        for a in parents:
            if a[1].contains(la, lo):
                return f"{a[0]} - {nm.strip()}"
        best = min(nodes_sub, key=lambda x: hav((x[1], x[2]), (la, lo)), default=None)
        return f"{best[0]} - {nm.strip()}" if best and hav((best[1], best[2]), (la, lo)) < 2500 else nm

    places = [(full_block(p[0], p[3], p[4]) if p[2] == "area" else p[0], p[1], "block" if p[2] == "area" and "قطعة" in p[0] else p[2], *p[3:]) for p in places]
    areas = [(full_block(a[0], *map(float, a[1].rings[0].mean(axis=0))), a[1], a[2]) for a in areas]
    table = {p[1].lower().replace("-", " "): p[0] for p in places if p[2] == "area" and p[1] and re.search(r"[\u0600-\u06ff]", p[0])}
    for r in roads:
        r[2]["dest"] = arabic_sign(r[2]["dest"], table)

    # تقسيم الطرق عند التقاطعات
    for _, pts, _ in roads:
        for p in pts:
            usage[p] += 1
        usage[pts[0]] += 1
        usage[pts[-1]] += 1
    node_ix, node_ll = {}, []

    def node(ref):
        if ref not in node_ix:
            node_ix[ref] = len(node_ll)
            node_ll.append(coords[ref])
        return node_ix[ref]

    def fresh(ref):
        node_ll.append(coords[ref])
        return len(node_ll) - 1

    edges = []  # (a, b, shape, info, way, refA, refB)
    for wid, pts, info in roads:
        start = 0
        a = fresh(pts[0]) if pts[0] in blocked else node(pts[0])
        for i in range(1, len(pts)):
            end = i == len(pts) - 1
            if not end and usage[pts[i]] < 2 and pts[i] not in blocked:
                continue
            b = fresh(pts[i]) if pts[i] in blocked else node(pts[i])
            shape = [coords[p] for p in pts[start:i + 1]]
            edges.append((a, b, shape, info, wid, pts[start], pts[i]))
            start = i
            if not end:
                a = fresh(pts[i]) if pts[i] in blocked else b

    # أكبر شبكة مترابطة فقط، عشان ما نوقف بشارع معزول
    n = len(node_ll)
    ra, ca = [], []
    for a, b, _, info, *_ in edges:
        if info["flags"] & F_FWD:
            ra.append(a); ca.append(b)
        if info["flags"] & F_BWD:
            ra.append(b); ca.append(a)
    _, lab = connected_components(coo_matrix((np.ones(len(ra), dtype=np.int8), (ra, ca)), shape=(n, n)), directed=True, connection="strong")
    main_lab = np.bincount(lab).argmax()
    stats["edges_before_scc"] = len(edges)
    edges = [e for e in edges if lab[e[0]] == main_lab and lab[e[1]] == main_lab]
    remap = {}
    for e in edges:
        for x in e[:2]:
            remap.setdefault(x, len(remap))
    inv = sorted(remap, key=remap.get)

    strings, sidx = [""], {"": 0}

    def s(v):
        if v not in sidx:
            sidx[v] = len(strings)
            strings.append(v)
        return sidx[v]

    col = {k: array(c) for k, c in dict(a="I", b="I", ss="I", sc="H", ln="f", fl="B", cl="B", sp="B", la="B", lm="B", nm="I", rf="I", ds="I", tf="I", tb="I").items()}
    slat, slon = array("i"), array("i")
    by_way_node = collections.defaultdict(list)
    for i, (a, b, shape, info, wid, r1, r2) in enumerate(edges):
        col["a"].append(remap[a]); col["b"].append(remap[b])
        col["ss"].append(len(slat)); col["sc"].append(len(shape))
        col["ln"].append(sum(hav(shape[j], shape[j + 1]) for j in range(len(shape) - 1)))
        col["fl"].append(info["flags"]); col["cl"].append(info["cls"]); col["sp"].append(info["speed"]); col["la"].append(info["lanes"]); col["lm"].append(info["limit"])
        stats["limit_edges"] += bool(info["limit"])
        col["nm"].append(s(info["name"])); col["rf"].append(s(info["ref"])); col["ds"].append(s(info["dest"]))
        col["tf"].append(s(info["tlf"])); col["tb"].append(s(info["tlb"]))
        for la, lo in shape:
            slat.append(round(la * 1e6)); slon.append(round(lo * 1e6))
        by_way_node[(wid, r1)].append(i)
        by_way_node[(wid, r2)].append(i)
        stats["link_edges"] += bool(info["flags"] & F_LINK)
        stats["bridge_edges"] += bool(info["flags"] & F_BRIDGE)
        stats["dest_edges"] += bool(info["dest"])
        stats["turnlane_edges"] += bool(info["tlf"] or info["tlb"])
        stats["named_edges"] += bool(info["name"])

    rv = array("I")
    for fw, via, tw, only in restr:
        if via not in node_ix or node_ix[via] not in remap:
            continue
        for fe in by_way_node.get((fw, via), []):
            for te in by_way_node.get((tw, via), []):
                rv.extend([fe, remap[node_ix[via]], te, only])
    stats["restrictions"] = len(rv) // 4

    blob, offs = bytearray(), array("I", [0])
    for v in strings:
        blob += v.encode()
        offs.append(len(blob))
    nlat = array("i", [round(node_ll[i][0] * 1e6) for i in inv])
    nlon = array("i", [round(node_ll[i][1] * 1e6) for i in inv])

    with open(f"{out}/kuwait.graph", "wb") as f:
        f.write(b"DRB2")
        f.write(struct.pack("<6I", len(inv), len(edges), len(slat), len(strings), len(blob), len(rv) // 4))
        for arr in (nlat, nlon, slat, slon, col["a"], col["b"], col["ss"], col["ln"], col["nm"], col["rf"], col["ds"], col["tf"], col["tb"], rv, offs,
                    col["sc"], col["fl"], col["cl"], col["sp"], col["la"], col["lm"]):
            f.write(arr.tobytes())
        f.write(bytes(blob))
    stats["nodes"], stats["edges"], stats["shape"] = len(inv), len(edges), len(slat)

    # فهرس البحث
    suburbs = [(p[0], p[3], p[4]) for p in places if p[2] == "area" and p[5] in ("suburb", "town", "city", "neighbourhood", "village", "quarter")]
    smallest = sorted(areas, key=lambda x: -x[2])

    def area_of(la, lo):
        for nm, poly, _ in smallest:
            if poly.contains(la, lo):
                return nm
        best, bd = "", 4000
        for nm, a, b in suburbs:
            if abs(a - la) < 0.04 and abs(b - lo) < 0.04:
                d = hav((a, b), (la, lo))
                if d < bd:
                    best, bd = nm, d
        return best

    streets = collections.defaultdict(list)
    for e in edges:
        nm = e[3]["name"]
        if nm:
            mid = e[2][len(e[2]) // 2]
            streets[(nm, round(mid[0] / 0.02), round(mid[1] / 0.02))].append((mid, e[3]["name_en"]))
    for (nm, _, _), v in streets.items():
        (la, lo), en = v[len(v) // 2]
        places.append((nm, en, "street", la, lo, "", ("", "", "")))

    here = os.path.dirname(os.path.abspath(__file__))
    for line in open(os.path.join(here, "extra_places.tsv"), encoding="utf-8"):
        f = line.rstrip("\n").split("\t")
        if len(f) >= 5 and not line.startswith("#"):
            f += [""] * (8 - len(f))
            places.append((f[0], f[1], f[2], float(f[3]), float(f[4]), "", (f[5], f[6], f[7])))
            stats["manual_places"] += 1
    base = [(p[0], p[1], p[2], p[3], p[4], (1 if p[2] != "parking" else 0) if p[5] == "auto" else 9 if p[2] in ("mall", "hospital", "airport", "coop") else 6, p[6]) for p in places]
    if overture:
        extra = [r for r in mp.load(overture, stats) if border.contains(r[3], r[4])]
        stats["overture_kept"] = len(extra)
        if atp:
            extra += [r for r in mp.load_atp(atp, stats) if border.contains(r[3], r[4])]
        base = mp.merge(base, extra, stats)
    seen, rows, feats = set(), [], []
    for nm, en, kd, la, lo, weight, (ph, ln, oh) in base:
        nm = re.sub(r"\s+", " ", nm).strip()
        en = re.sub(r"\s+", " ", en).strip()
        ar = "" if kd in ("area", "block") else area_of(la, lo)
        m = re.match(r"^Terminal\s*(\d)$", en or nm) if kd == "airport" else None
        if m:
            nm, en = f"مطار الكويت - مبنى الركاب {m.group(1)}", f"Kuwait Airport Terminal {m.group(1)} T{m.group(1)}"
        if kd == "place" and re.search(r"\bmall\b|مول|مجمع|أفنيوز|افنيوز", f"{nm} {en}", re.I):
            kd = "mall"
        if kd == "airport" and en == "Kuwait International Airport":
            la, lo = 29.23973, 47.971406  # مبنى الركاب، مو نص المدرج
        key = (nm, kd, ar) if kd in ("street", "area", "block") else (nm, kd, round(la, 3), round(lo, 3))
        if not nm or key in seen:
            continue
        seen.add(key)
        both = f"{nm} {en}"
        if (mp.COOP.search(both) or "جمعية" in nm) and (kd in ("market", "shop", "place", "mall") and not re.search("خير|نفع|هلال|مهندس|محام|معلم|صحف|إصلاح|صيدل|pharm", both, re.I)):
            kd = "coop"
        extra_names = mp.alias(both) + (" جمعية تعاونية" if kd == "coop" and "جمعية" not in nm else "")
        en_out = " ".join(x for x in ((en if en != nm else ""), extra_names.strip()) if x)
        if kd not in ("street", "area", "block"):
            feats.append('{"type":"Feature","properties":{"i":%d,"n":%s,"k":"%s","w":%d},"geometry":{"type":"Point","coordinates":[%.6f,%.6f]}}' % (len(rows), json.dumps(nm, ensure_ascii=False), kd, weight, lo, la))
        rows.append((nm, en_out, kd, ar, f"{la:.6f}", f"{lo:.6f}", str(weight), ph, ln, oh))
        stats["with_phone"] += bool(ph)
        stats["with_hours"] += bool(oh)
        stats["place_" + kd] += 1
    with open(f"{out}/places.tsv", "w", encoding="utf-8") as f:
        for r in rows:
            f.write("\t".join(r) + "\n")
    with open(f"{out}/poi.geojson", "w", encoding="utf-8") as f:
        f.write('{"type":"FeatureCollection","features":[' + ",\n".join(feats) + "]}")
    stats["places"] = len(rows)
    stats["places_with_area"] = sum(bool(r[3]) for r in rows)
    for k, v in addr.most_common(8):
        stats[k] = v
    for k, v in camlim.items():
        if k in cams and not cams[k][2]:
            cams[k][2] = v
    uniq = []
    for la, lo, lm in cams.values():
        if (not border or border.contains(la, lo)) and all(hav((la, lo), c[:2]) > 25 for c in uniq):
            uniq.append((la, lo, lm))
    bumps = [b for b in bumps if not border or border.contains(*b)]
    with open(f"{out}/hazards.tsv", "w") as f:
        for c in uniq:
            f.write(f"{c[0]:.6f}\t{c[1]:.6f}\tcamera\t{c[2]}\t0\n")
        for road, la, lo in ANNOUNCED:
            pts = [p for e in edges if e[3]["name"] == road and not e[3]["flags"] & F_LINK for p in e[2]]
            if pts:
                p = min(pts, key=lambda p: hav(p, (la, lo)))
                stats[f"announced {road} {p[0]:.4f},{p[1]:.4f}"] = round(hav(p, (la, lo)))
                f.write(f"{p[0]:.6f}\t{p[1]:.6f}\tphone\t0\t1\n")
        for b in bumps:
            f.write(f"{b[0]:.6f}\t{b[1]:.6f}\tbump\t0\t0\n")
    stats["cameras"], stats["bumps"] = len(uniq), len(bumps)
    # لوحات السرعة على الخريطة: وحدة كل كيلو ونص تقريباً لكل طريق واتجاه
    put = collections.defaultdict(list)
    for e in sorted(edges, key=lambda e: e[3]["cls"]):
        inf = e[3]
        if inf["limit"] and not inf["flags"] & F_LINK and inf["cls"] <= 6 and inf["limit"] >= 20:
            m = e[2][len(e[2]) // 2]
            gap = 1500 if inf["cls"] <= 2 else 700
            if all(hav(m, x) > gap for x in put[(inf["limit"], inf["name"] or inf["cls"])]):
                put[(inf["limit"], inf["name"] or inf["cls"])].append(m)
    signs = [(m, k[0]) for k, v in put.items() for m in v]
    with open(f"{out}/limits.geojson", "w") as f:
        f.write('{"type":"FeatureCollection","features":[' + ",".join('{"type":"Feature","properties":{"v":%d},"geometry":{"type":"Point","coordinates":[%.5f,%.5f]}}' % (v, m[1], m[0]) for m, v in signs) + "]}")
    stats["limit_signs"] = len(signs)
    with open(f"{out}/signs.txt", "w", encoding="utf-8") as f:
        f.write("\n".join(sorted({e[3]["dest"] for e in edges if e[3]["dest"]})))
    print(json.dumps(stats, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2], "--no-clip" not in sys.argv, *[a for a in sys.argv[3:] if not a.startswith("--")])

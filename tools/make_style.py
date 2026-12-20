"""يولّد نمط الخريطة (نهاري وليلي). الفكرة: الشوارع والمخارج واضحة ومفصولة، وباقي التفاصيل هادية."""
import json, os, sys

LIGHT = dict(land="#F2F0EA", urban="#ECE9E1", sand="#F4EFE2", green="#D5E6C6", water="#A8D2EA", building="#E0DBD0", aero="#E3E1EA",
             case="#B9B3A6", hwcase="#C9973E", hw="#FBD98B", major="#FFF3CF", minor="#FFFFFF", ramp="#FFE9B5", rampcase="#B98A35",
             bridgecase="#6F6757", text="#3B3A36", sub="#6E6A61", halo="#FFFFFF", watertext="#3F7796", border="#9C8FA8",
             route="#1F6FD6", routecase="#FFFFFF", branch="#4A5568", dot="#FFFFFF")
DARK = dict(land="#171B22", urban="#1B2029", sand="#1A1E25", green="#1D2B25", water="#0E2A3C", building="#232934", aero="#222735",
            case="#0D1015", hwcase="#0D1015", hw="#7A6535", major="#4A505C", minor="#353C48", ramp="#665733", rampcase="#0D1015",
            bridgecase="#A7A08E", text="#DADDE3", sub="#9AA1AD", halo="#12151B", watertext="#6FA6C4", border="#6A6078",
            route="#4C9BFF", routecase="#0A1626", branch="#B6BECB", dot="#0A1626")

NAME = ["coalesce", ["get", "name:ar"], ["get", "name"]]
COMMON = json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "common_names.json"), encoding="utf-8"))
ROAD = ["match", ["coalesce", ["get", "name:ar"], ["get", "name"], ""], *[x for kv in COMMON.items() for x in kv], NAME]


def width(*pairs):
    return ["interpolate", ["exponential", 1.6], ["zoom"], *[x for p in pairs for x in p]]


W = {
    "motorway": [(6, .8), (10, 2.2), (13, 5), (16, 14), (18, 50)],
    "trunk": [(6, .6), (10, 1.8), (13, 4.4), (16, 13), (18, 46)],
    "primary": [(9, .8), (11, 1.6), (13, 3.6), (16, 11), (18, 38)],
    "secondary": [(10, .6), (12, 1.6), (14, 4), (16, 10), (18, 34)],
    "tertiary": [(11, .5), (13, 1.8), (16, 9), (18, 30)],
    "minor": [(13, .6), (15, 3), (16, 6.5), (18, 24)],
    "service": [(14, .5), (16, 3.5), (18, 13)],
    "ramp": [(11, .7), (13, 1.8), (15, 4.4), (16, 7.5), (18, 26)],
}


def style(p):
    src = "osm"
    L = [dict(id="background", type="background", paint={"background-color": p["land"]})]

    def fill(i, layer, color, flt=None, **kw):
        d = dict(id=i, type="fill", source=src, paint={"fill-color": color, **kw.pop("paint", {})}, **{"source-layer": layer}, **kw)
        if flt:
            d["filter"] = flt
        L.append(d)

    fill("residential", "landuse", p["urban"], ["in", ["get", "class"], ["literal", ["residential", "suburb", "neighbourhood", "commercial", "retail"]]])
    fill("sand", "landcover", p["sand"], ["==", ["get", "class"], "sand"])
    fill("grass", "landcover", p["green"], ["in", ["get", "class"], ["literal", ["grass", "wood", "farmland"]]], paint={"fill-opacity": .7})
    fill("park", "landuse", p["green"], ["in", ["get", "class"], ["literal", ["cemetery", "stadium", "pitch"]]], paint={"fill-opacity": .5})
    fill("parks", "park", p["green"], paint={"fill-opacity": .25})
    fill("water", "water", p["water"])
    fill("aeroway", "aeroway", p["aero"], ["==", ["geometry-type"], "Polygon"], minzoom=10)
    L.append({"id": "runway", "type": "line", "source": src, "source-layer": "aeroway", "minzoom": 10, "filter": ["==", ["get", "class"], "runway"],
              "paint": {"line-color": p["aero"], "line-width": width((10, 2), (14, 18), (18, 120))}})
    fill("building", "building", p["building"], minzoom=15, paint={"fill-opacity": ["interpolate", ["linear"], ["zoom"], 15, 0, 16, .8]})
    L.append({"id": "border", "type": "line", "source": src, "source-layer": "boundary", "filter": ["all", ["==", ["get", "admin_level"], 2], ["!=", ["get", "maritime"], 1]],
              "paint": {"line-color": p["border"], "line-width": 1.6, "line-dasharray": [4, 2]}})

    ramp = ["==", ["get", "ramp"], 1]
    kinds = [("service", ["service"], "service", "minor", "case", 14), ("minor", ["minor"], "minor", "minor", "case", 12.5),
             ("tertiary", ["tertiary"], "tertiary", "minor", "case", 11), ("secondary", ["secondary"], "secondary", "major", "case", 10),
             ("ramp", ["motorway", "trunk", "primary", "secondary", "tertiary"], "ramp", "ramp", "rampcase", 11),
             ("primary", ["primary"], "primary", "major", "case", 8), ("trunk", ["trunk"], "trunk", "hw", "hwcase", 5), ("motorway", ["motorway"], "motorway", "hw", "hwcase", 5)]

    def roads(tag, brunnel):
        if brunnel == "bridge":
            b = ["==", ["get", "brunnel"], "bridge"]
        elif brunnel == "tunnel":
            b = ["==", ["get", "brunnel"], "tunnel"]
        else:
            b = ["!", ["in", ["coalesce", ["get", "brunnel"], ""], ["literal", ["bridge", "tunnel"]]]]
        for part in ("case", "fill"):
            for name, classes, w, c, cc, mz in kinds:
                is_ramp = ramp if name == "ramp" else ["!", ramp]
                f = ["all", ["==", ["geometry-type"], "LineString"], ["in", ["get", "class"], ["literal", classes]], b]
                if name not in ("minor", "service"):
                    f.append(is_ramp)
                extra = (3.2 if brunnel == "bridge" else 2) if part == "case" else 0
                color = (p["bridgecase"] if brunnel == "bridge" else p[cc]) if part == "case" else p[c]
                ws = [(z, round(v + extra * (1 if z >= 13 else .45), 2)) for z, v in W[w]]
                paint = {"line-color": color, "line-width": width(*ws)}
                if brunnel == "tunnel":
                    paint["line-opacity"] = .55
                L.append({"id": f"{tag}-{name}-{part}", "type": "line", "source": src, "source-layer": "transportation", "minzoom": mz, "filter": f,
                          "layout": {"line-cap": "butt" if brunnel else "round", "line-join": "round"}, "paint": paint})

    roads("tunnel", "tunnel")
    roads("road", None)
    roads("bridge", "bridge")

    halo = {"text-halo-color": p["halo"], "text-halo-width": 1.6}

    def text(i, layer, size, flt, color="text", font="Noto Sans Regular", minzoom=0, maxzoom=24, layout=None, field=NAME):
        L.append({"id": i, "type": "symbol", "source": src, "source-layer": layer, "minzoom": minzoom, "maxzoom": maxzoom, "filter": flt,
                  "layout": {"text-field": field, "text-font": [font], "text-size": size, "text-max-width": 8, **(layout or {})},
                  "paint": {"text-color": p[color], **halo}})

    line = {"symbol-placement": "line", "symbol-spacing": 380, "text-rotation-alignment": "map", "text-pitch-alignment": "viewport"}
    text("label-street", "transportation_name", 11.5, ["in", ["get", "class"], ["literal", ["minor", "service", "tertiary"]]], "sub", minzoom=15, layout=line)
    text("label-road", "transportation_name", 12.5, ["in", ["get", "class"], ["literal", ["motorway", "trunk", "primary", "secondary"]]], "text", "Noto Sans Bold", 12, layout=line, field=ROAD)
    # المسار: التفرعات متقطعة، وخطنا نحيل فوقها
    L.append(dict(id="alternates", type="line", source="alternates", layout={"line-cap": "round", "line-join": "round"}, paint={"line-color": p["sub"], "line-width": 4, "line-opacity": .6}))
    rnd = {"line-cap": "round", "line-join": "round"}
    L.append(dict(id="traveled", type="line", source="traveled", layout=rnd, paint={"line-color": p["sub"], "line-width": 3, "line-opacity": .45}))
    L.append(dict(id="branches", type="line", source="branches", minzoom=13.5, layout={"line-join": "round"},
                  paint={"line-color": p["branch"], "line-width": 2.6, "line-dasharray": [2.2, 1.8]}))
    L.append(dict(id="route-case", type="line", source="route", layout=rnd, paint={"line-color": p["routecase"], "line-width": 8}))
    L.append(dict(id="route", type="line", source="route", layout=rnd, paint={"line-color": p["route"], "line-width": 5}))
    L.append(dict(id="forks", type="circle", source="forks", minzoom=13, paint={"circle-color": p["dot"], "circle-radius": 4.5, "circle-stroke-color": p["route"], "circle-stroke-width": 2.5}))

    text("label-water", "water_name", 13, ["has", "name"], "watertext", "Noto Sans Italic")
    kinds_color = ["match", ["get", "k"], ["restaurant", "cafe"], "#D9772B", ["coop", "market", "mall", "shop"], "#2F7FD0", ["hospital", "clinic", "pharmacy"], "#D1495B",
                   ["mosque"], "#2E8B57", ["fuel", "car", "parking"], "#6B5FA8", ["park", "beach", "sport"], "#4A9A4A", "#7A7F88"]
    # الأهم يظهر أول، والباقي كل ما قرّبت
    for z, mz, f in (("a", 14.5, ["in", ["get", "k"], ["literal", ["coop", "hospital", "mall", "airport", "university"]]]),
                     ("b", 16, ["all", [">", ["get", "w"], 0], ["!", ["in", ["get", "k"], ["literal", ["coop", "hospital", "mall", "airport", "university"]]]]])):
        L.append({"id": f"poi-{z}", "type": "symbol", "source": "places", "minzoom": mz, "filter": f,
                  "layout": {"icon-image": ["concat", "poi-", ["get", "k"]], "icon-size": 1, "icon-allow-overlap": False, "text-field": ["get", "n"], "text-font": ["Noto Sans Regular"],
                             "text-size": 11, "text-max-width": 9, "text-anchor": "top", "text-offset": [0, 1.0], "text-optional": True, "symbol-sort-key": ["-", 10, ["get", "w"]]},
                  "paint": {"text-color": kinds_color, **halo}})
    text("label-block", "place", 12, ["in", ["get", "class"], ["literal", ["neighbourhood", "quarter", "hamlet", "isolated_dwelling"]]], "sub", minzoom=13.5)
    text("label-suburb", "place", ["interpolate", ["linear"], ["zoom"], 10, 11, 14, 15], ["in", ["get", "class"], ["literal", ["suburb", "village"]]], "text", "Noto Sans Bold", 10.5)
    text("label-town", "place", ["interpolate", ["linear"], ["zoom"], 7, 12, 13, 18], ["in", ["get", "class"], ["literal", ["town", "city"]]], "text", "Noto Sans Bold", 6, 14.5)

    L.append(dict(id="limits", type="symbol", source="limits", minzoom=12.5, layout={"icon-image": ["concat", "lim-", ["to-string", ["get", "v"]]], "icon-padding": 14}))
    L.append(dict(id="bumps", type="symbol", source="hazards", minzoom=14.5, filter=["in", ["get", "k"], ["literal", ["bump", "hole", "school", "black", "danger"]]],
                  layout={"icon-image": ["concat", "hz-", ["get", "k"]], "icon-allow-overlap": True, "icon-ignore-placement": True}))
    L.append(dict(id="cameras", type="symbol", source="hazards", minzoom=10.5, filter=["in", ["get", "k"], ["literal", ["camera", "phone", "redlight", "average", "tunnel", "mobile", "likely"]]],
                  layout={"icon-image": ["concat", "hz-", ["get", "k"]], "icon-allow-overlap": True, "icon-ignore-placement": True}))
    L.append(dict(id="saved", type="symbol", source="saved", layout={"icon-image": ["get", "icon"], "icon-allow-overlap": True, "icon-ignore-placement": True, "icon-anchor": "bottom",
                  "text-field": ["step", ["zoom"], "", 13, ["get", "n"]], "text-font": ["Noto Sans Bold"], "text-size": 12, "text-anchor": "top", "text-offset": [0, .25], "text-optional": True},
                  paint={"text-color": p["text"], **halo}))
    L.append(dict(id="pin", type="symbol", source="pin", layout={"icon-image": "pin", "icon-anchor": "bottom", "icon-allow-overlap": True, "icon-ignore-placement": True}))
    L.append(dict(id="puck", type="symbol", source="puck", layout={"icon-image": "puck", "icon-rotate": ["get", "bearing"], "icon-rotation-alignment": "map",
                  "icon-pitch-alignment": "map", "icon-allow-overlap": True, "icon-ignore-placement": True}))

    empty = {"type": "FeatureCollection", "features": []}
    return {"version": 8, "name": "Darbak", "center": [47.98, 29.34], "zoom": 10,
            "glyphs": "__BUNDLE__/fonts/{fontstack}/{range}.pbf",
            "sources": {"osm": {"type": "vector", "url": "pmtiles://__BUNDLE__/kuwait.pmtiles",
                                    "attribution": '<a href="https://www.openstreetmap.org/copyright">© OpenStreetMap contributors</a> <a href="https://openmaptiles.org">© OpenMapTiles</a> <a href="https://overturemaps.org">Overture Maps</a>'},
                        **{k: {"type": "geojson", "data": empty} for k in ("places", "alternates", "saved", "hazards", "limits", "traveled", "branches", "route", "forks", "pin", "puck")}},
            "layers": L}


out = sys.argv[1]
for n, p in (("light", LIGHT), ("dark", DARK)):
    json.dump(style(p), open(f"{out}/style-{n}.json", "w"), ensure_ascii=False, separators=(",", ":"))

"""Build BeastScout's two data files.

  Community.lua  ns.COMMUNITY: our own data, merged from contributions/*.lua
                 (lines from /beastscout export). BeastScout checks this first.
  Handbook.lua   ns.HANDBOOK: fallback converted from Hunter's Handbook's
                 BestiaryData.lua (GPLv3, by Wood), vendored in vendor/HuntersHandbook/.

Merging contributions, per beast and per field (speed, teaches):
  - the most trusted source wins: checked > tame > lore > seen. 'checked' is a
    pet's spellbook and swing timer checked by hand (contributions/corrections.lua).
    It's written out as 'tame', which the addon knows.
  - among reports from that source, the most common value wins (ties: newest file)
  - <field>Reports counts the reports that agree with the winner
  - level ranges only widen

Usage:
  python tools/build_bestiary.py [--contributions "contributions/*.lua"] [--handbook path]
"""

import argparse
import glob
import re
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TRUST = {"seen": 1, "lore": 2, "tame": 3, "checked": 4}

FAMILY_HELPER = re.compile(r'local function (Add\w+)\(id, data\)\s*data\.family = "([^"]+)"')
RECORD = re.compile(r'^(Add\w+)\((\d+), \{(.*?)^\}\)', re.M | re.S)
TEACH = re.compile(r'\{ability="([^"]+)", rank=(\d+)\}')
KNOWN = re.compile(r'knownAbilities=\{([^}]*)\}')
PASSIVES = ("Faster Attack", "Slower Attack")
# One line of our own format: [id] = { name="..", family="..", ... },
OURS = re.compile(r'^\s*\[(\d+)\] = \{(.*)\},\s*(?:--.*)?$', re.M)  # a line may end in a comment
OURS_TEACH = re.compile(r'\{"([^"]+)", (\d+)\}')


def field(body, key, pattern=r'"([^"]*)"'):
    m = re.search(r'\b' + key + '=' + pattern, body)
    return m.group(1) if m else None


def number(body, key):
    v = field(body, key, r'([0-9.]+)')
    return float(v) if v is not None else None


def parse_handbook(path):
    text = Path(path).read_text(encoding="utf-8")
    families = dict(FAMILY_HELPER.findall(text))
    beasts = {}
    for helper, npc_id, body in RECORD.findall(text):
        beasts[int(npc_id)] = {
            "name": field(body, "name"),
            "family": families[helper],
            "levelMin": number(body, "levelMin"),
            "levelMax": number(body, "levelMax"),
            "speed": number(body, "attackSpeed"),
            "teaches": [(a, int(r)) for a, r in TEACH.findall(body)],
            "passive": passive_of(body),
            "zones": unique(re.findall(r'zone="([^"]+)"', body)),
            "spots": unique_spots((z, float(x), float(y)) for z, x, y in SPOT.findall(body)),
        }
    return beasts


MAX_ZONES = 3
MAX_SPOTS = 4
SPOT = re.compile(r'\{zone="([^"]+)", x=([0-9.]+), y=([0-9.]+)')
OURS_SPOT = re.compile(r'\{"([^"]+)", ([0-9.]+), ([0-9.]+)\}')


def unique_spots(spots):
    """First MAX_SPOTS spawn points (zone, x, y), skipping near-duplicates."""
    out = []
    for z, x, y in spots:
        if all(z != oz or abs(x - ox) + abs(y - oy) > 2 for oz, ox, oy in out):
            out.append((z, x, y))
    return out[:MAX_SPOTS]


def unique(items):
    """First MAX_ZONES distinct items, in order."""
    out = []
    for item in items:
        if item not in out:
            out.append(item)
    return out[:MAX_ZONES]


def passive_of(body):
    """The Faster/Slower Attack a beast comes with. It sets the pet's swing
    timer, and some beasts list it only under knownAbilities."""
    known = KNOWN.search(body)
    for ability, rank in re.findall(r'\["([^"]+)"\]=(\d+)', known.group(1) if known else ""):
        if ability in PASSIVES:
            return (ability, int(rank))
    return None


def parse_ours_text(text):
    """Lines in our format. Teaches without a source count as 'lore'; speeds
    count only when measured on a fresh tame."""
    beasts = {}
    for npc_id, body in OURS.findall(text):
        teaches = OURS_TEACH.findall(field(body, "teaches", r'\{(.*?) \}') or "")
        b = {
            "name": field(body, "name"),
            "family": field(body, "family"),
            "levelMin": number(body, "levelMin"),
            "levelMax": number(body, "levelMax"),
            "speed": number(body, "speed"),
            "teaches": [(a, int(r)) for a, r in teaches],
            "zones": unique(re.findall(r'"([^"]+)"', field(body, "zones", r'\{(.*?) \}') or "")),
            "spots": unique_spots((z, float(x), float(y))
                                  for z, x, y in OURS_SPOT.findall(field(body, "spots", r'\{ (.*?) \}') or "")),
        }
        # A wild beast's own swing timer says nothing about the pet's, so
        # 'seen' speeds (and old exports without a source) are dropped.
        b["rare"] = re.search(r"\brare=true\b", body) is not None
        b["speedSource"] = field(body, "speedSource")
        if b["speedSource"] not in ("tame", "checked"):
            b["speed"], b["speedSource"] = None, None
        else:
            b["speed"] = snap_speed(b["speed"])
        b["teachesSource"] = field(body, "teachesSource") or ("lore" if b["teaches"] else None)
        beasts[int(npc_id)] = b
    return beasts


def known_speeds():
    """Pet speeds from ns.PASSIVE_SPEED in Data.lua, plus 2.0 for no passive."""
    data = (ROOT / "Data.lua").read_text(encoding="utf-8")
    block = re.search(r"ns\.PASSIVE_SPEED = \{(.*?)\n\}", data, re.S).group(1)
    return {2.0} | {float(v) for v in re.findall(r"(?<![\[\w])(\d+\.\d+)", block)}


def faster_attack_speeds():
    """{rank: speed} for Faster Attack, from ns.PASSIVE_SPEED in Data.lua."""
    data = (ROOT / "Data.lua").read_text(encoding="utf-8")
    row = re.search(r'\["Faster Attack"\] = \{([^}]*)\}', data).group(1)
    return {i + 1: float(v) for i, v in enumerate(re.findall(r"\d+\.\d+", row))}


def fix_old_ranks(teaches, handbook_teaches):
    """Same as ns.FixOldRanks in Collect.lua: Faster Attack ranks read by
    0.11.0 to 0.13.14 had I and II as 1, III as 2, IV and V as 5. A 2 was III;
    a 1 or 5 follows the Hunter's Handbook when it names one of the two ranks,
    otherwise it stays. Returns (teaches, changed)."""
    hb = dict(handbook_teaches or []).get("Faster Attack")
    out, changed = [], False
    for name, rank in teaches:
        if name == "Faster Attack":
            fixed = 3 if rank == 2 else 2 if rank == 1 and hb == 2 else 4 if rank == 5 and hb == 4 else rank
            changed = changed or fixed != rank
            rank = fixed
        out.append((name, rank))
    return out, changed


def fix_old_beast(b, handbook_teaches):
    """A tame report from before 0.13.15, translated; its speed follows the rank."""
    if b.get("teachesSource") != "tame" or not b.get("teaches"):
        return b
    b["teaches"], changed = fix_old_ranks(b["teaches"], handbook_teaches)
    rank = dict(b["teaches"]).get("Faster Attack")
    if changed and b.get("speed") and rank:
        b["speed"] = faster_attack_speeds().get(rank, b["speed"])
    return b


PASSIVES = ("Faster Attack", "Slower Attack")


def fill_missing_passive(beasts, counted=None):
    """Tames that list skills but no passive, where at least two other tames
    agree on one passive and outnumber every other passive reported (one
    stray Faster Attack V among four VIs mustn't stop it): the passive was missed (some translated
    clients' names for a rank didn't match, see FindPassiveByIcon in
    Collect.lua), and a passive can't be read by mistake, so those tames get
    it, with its speed. Not when more tames list none than vouch for it: that
    many misses is less likely than the beast having none (Ice Claw Bear: four
    without, two with Slower Attack II, and a pet timed at 2.0). A tame's speed
    can't settle it, as it's worked out from the passive that was read.
    counted says which reports may vouch for a passive, or against it
    (first-hand ones); by default all. Returns a new list."""
    counted = list(counted) if counted is not None else [True] * len(beasts)
    votes, plain = Counter(), 0
    for b, ok in zip(beasts, counted):
        if ok and b.get("teachesSource") == "tame":
            passives = [t for t in b.get("teaches") or [] if t[0] in PASSIVES]
            for name, rank in passives:
                votes[(name, rank)] += 1
            if b.get("teaches") and not passives:
                plain += 1
    if not votes:
        return list(beasts)
    (name, rank), n = votes.most_common(1)[0]
    if n < 2 or n <= sum(votes.values()) - n or plain > n:
        return list(beasts)
    speed = faster_attack_speeds().get(rank) if name == "Faster Attack" else None
    out = []
    for b in beasts:
        teaches = b.get("teaches") or []
        if b.get("teachesSource") == "tame" and teaches and not any(t[0] in PASSIVES for t in teaches):
            b = dict(b, teaches=sorted(list(teaches) + [(name, rank)]),
                     speed=speed, speedSource="tame" if speed else None)
        out.append(b)
    return out


def snap_speed(speed):
    """Same as Collect.lua's Snap: a live pet reads slightly off (2.0 showed
    as 1.961 in game), so snap readings within 0.06 of a known speed."""
    if speed is None:
        return None
    best = min(known_speeds(), key=lambda s: abs(s - speed))
    return best if abs(best - speed) <= 0.06 else round(speed, 2)


def parse_ours(path):
    return parse_ours_text(Path(path).read_text(encoding="utf-8"))


def pick(reports):
    """reports: [(order, source, value)] -> (value, source, agreeing count)."""
    best = max(TRUST[s] for _, s, _ in reports)
    top = [(o, s, v) for o, s, v in reports if TRUST[s] == best]
    counts = Counter(v for _, _, v in top)
    newest = {v: o for o, _, v in sorted(top)}
    value = max(counts, key=lambda v: (counts[v], newest[v]))
    return value, "tame" if top[0][1] == "checked" else top[0][1], counts[value]


def author_of(path):
    """The '-- author: name' line of a contribution file. Files without one
    count as their own author, so they can't be merged with anyone."""
    m = re.search(r"^-- author: (\S+)", Path(path).read_text(encoding="utf-8"), re.M)
    return m.group(1).lower() if m else "file:" + Path(path).name


def foreign_names(path, handbook):
    """The beasts this file names in another language than English: all the
    player's own lines, when most of their names for beasts the Hunter's
    Handbook knows differ from its English ones. Lines passed on for someone
    else say nothing about the player's language, so they never count."""
    text = Path(path).read_text(encoding="utf-8")
    own = parse_ours_text("\n".join(line for line in text.splitlines() if not line.rstrip().endswith("-- passed on")))
    known = [b["name"] == handbook[i]["name"] for i, b in own.items()
             if b["name"] and handbook.get(i, {}).get("name")]
    return set(own) if known.count(False) > known.count(True) else set()


def merge_contributions(paths, handbook=None):
    # One report per author per beast: a player who exports and submits
    # everything again replaces their old report instead of counting twice.
    latest_by_author = {}
    for order, path in enumerate(paths):
        author = author_of(path)
        foreign = foreign_names(path, handbook or {})
        for npc_id, b in parse_ours(path).items():
            b["foreignName"] = npc_id in foreign
            latest_by_author[(npc_id, author)] = (order, b)
    reports = {}
    for (npc_id, _), row in sorted(latest_by_author.items(), key=lambda kv: kv[1][0]):
        reports.setdefault(npc_id, []).append(row)

    merged = {}
    for npc_id, rows in reports.items():
        rows = list(zip([o for o, _ in rows], fill_missing_passive([b for _, b in rows])))
        latest = rows[-1][1]
        # The name most reports use (a lone report in another language loses).
        # A name in plain English letters beats one in another script
        # (Chinese, Russian), however many use it: most players read Latin
        # letters, and the server's own names are English. French or Spanish
        # can be plain letters too ("Ours d'Hyjal corrompu"), so a name only
        # players of another language use loses as well.
        names = [b["name"] for _, b in rows if b["name"]]
        maybe_english = {b["name"] for _, b in rows if not b["foreignName"]}
        name = max(reversed(names), key=lambda n: (n.isascii(), n in maybe_english, names.count(n))) \
            if names else latest["name"]
        out = {"name": name, "family": latest["family"]}
        lows = [b["levelMin"] for _, b in rows if b["levelMin"] is not None]
        highs = [b["levelMax"] for _, b in rows if b["levelMax"] is not None]
        if lows:
            out["levelMin"] = min(lows)
        if highs:
            out["levelMax"] = max(highs)
        out["zones"] = unique(z for _, b in rows for z in b["zones"])
        out["spots"] = unique_spots(s for _, b in reversed(rows) for s in b["spots"])
        out["rare"] = any(b.get("rare") for _, b in rows)

        speeds = [(o, b["speedSource"], b["speed"]) for o, b in rows
                  if b["speed"] is not None and b["speedSource"] in TRUST]
        if speeds:
            out["speed"], out["speedSource"], out["speedReports"] = pick(speeds)

        teaches = [(o, b["teachesSource"], tuple(sorted(b["teaches"]))) for o, b in rows
                   if b["teaches"] and b["teachesSource"] in TRUST]
        if teaches:
            value, out["teachesSource"], out["teachesReports"] = pick(teaches)
            out["teaches"] = list(value)
        merged[npc_id] = out
    return merged


def lua_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def fmt_num(v):
    return str(int(v)) if v == int(v) else str(v)


def to_line(npc_id, b):
    parts = [f'name={lua_str(b["name"])}', f'family={lua_str(b["family"])}']
    for key in ("levelMin", "levelMax", "speed"):
        if b.get(key) is not None:
            parts.append(f"{key}={fmt_num(b[key])}")
    if b.get("speedSource"):
        parts.append(f'speedSource="{b["speedSource"]}"')
    if b.get("speedReports"):
        parts.append(f"speedReports={b['speedReports']}")
    if b.get("teaches"):
        inner = ", ".join(f"{{{lua_str(a)}, {r}}}" for a, r in b["teaches"])
        parts.append(f"teaches={{ {inner} }}")
    if b.get("teachesSource"):
        parts.append(f'teachesSource="{b["teachesSource"]}"')
    if b.get("passive"):
        parts.append(f'passive={{{lua_str(b["passive"][0])}, {b["passive"][1]}}}')
    if b.get("teachesReports"):
        parts.append(f"teachesReports={b['teachesReports']}")
    if b.get("rare"):
        parts.append("rare=true")
    if b.get("spots"):
        parts.append("spots={ " + ", ".join(f"{{{lua_str(z)}, {fmt_num(x)}, {fmt_num(y)}}}"
                                             for z, x, y in b["spots"]) + " }")
    if b.get("zones"):
        parts.append("zones={ " + ", ".join(lua_str(z) for z in b["zones"]) + " }")
    return f"    [{npc_id}] = {{ {', '.join(parts)} }},"


def write_table(path, table_name, comment, beasts):
    header = ["local _, ns = ...", "", "-- GENERATED by tools/build_bestiary.py. Do not edit by hand."]
    header += ["-- " + line for line in comment] + [f"ns.{table_name} = {{"]
    body = [to_line(i, beasts[i]) for i in sorted(beasts)]
    Path(path).write_text("\n".join(header + body + ["}", ""]), encoding="utf-8", newline="\n")


DEFAULT_CONTRIBUTIONS = str(ROOT / "contributions" / "*.lua")
DEFAULT_PET_STATS = ROOT / "contributions" / "pets" / "stats.lua"
PET_STAT = re.compile(r'^\s*\{ author="([^"]+)", family="([^"]+)", level=(\d+), ((?:\w+=\d+(?:, )?)+) \},\s*$', re.M)
# A reading's numbers: the pet's, then (since 0.13.13) its hunter's stamina at
# the health reading and total armor at the armor reading.
PET_STAT_FIELDS = ("health", "armor", "loyalty", "hunterStamina", "hunterArmor")


def parse_pet_stats(path):
    """{(author, family, level): {health, armor, loyalty, hunterStamina, hunterArmor}}
    from contributions/pets/stats.lua."""
    path = Path(path)
    if not path.exists():
        return {}
    out = {}
    for author, family, level, fields in PET_STAT.findall(path.read_text(encoding="utf-8")):
        values = {k: int(v) for k, v in re.findall(r"(\w+)=(\d+)", fields)}
        if "health" in values:
            out[(author, family, int(level))] = {k: values.get(k) for k in PET_STAT_FIELDS}
    return out


def pet_stat_line(key, s):
    author, family, level = key
    return (f'    {{ author={lua_str(author)}, family={lua_str(family)}, level={level}, '
            + ", ".join(f"{k}={s[k]}" for k in PET_STAT_FIELDS if s.get(k)) + " },")


def write_pet_stats_table(path, stats):
    """PetStats.lua: every reading, without who measured it."""
    lines = ["local _, ns = ...", "",
             "-- GENERATED by tools/build_bestiary.py from contributions/pets/stats.lua. Do not edit by hand.",
             "-- Pets' lowest health and armor, measured in game by BeastScout players,",
             "-- one row per player, family and pet level:",
             "-- { family, level, health, armor, hunter's stamina, hunter's armor }.",
             "ns.PET_STATS = {"]
    for (author, family, level), s in sorted(stats.items()):
        nums = [s.get(k) for k in ("health", "armor", "hunterStamina", "hunterArmor")]
        while nums and nums[-1] is None:
            nums.pop()
        lines.append(f'    {{ {lua_str(family)}, {level}, ' + ", ".join(str(v) if v else "nil" for v in nums) + " },")
    Path(path).write_text("\n".join(lines + ["}", ""]), encoding="utf-8", newline="\n")


DEFAULT_FOOD_KINDS = ROOT / "contributions" / "food" / "kinds.lua"
FOOD_LINE = re.compile(r'^\s*\{ author="([^"]+)", item=(\d+), yes="([^"]*)", no="([^"]*)" \},\s*$', re.M)


def food_kind_names():
    """The food kinds BeastScout shares, read from Food.lua so they stay in sync."""
    text = (ROOT / "Food.lua").read_text(encoding="utf-8")
    return re.findall(r'"([^"]+)"', re.search(r"ns\.FOOD_KIND_NAMES = \{([^}]*)\}", text).group(1))


def parse_food_kinds(path):
    """{(author, itemID): {"yes": set, "no": set}} from contributions/food/kinds.lua."""
    path = Path(path)
    if not path.exists():
        return {}
    out = {}
    for author, item, yes, no in FOOD_LINE.findall(path.read_text(encoding="utf-8")):
        out[(author, int(item))] = {"yes": {k for k in yes.split(",") if k}, "no": {k for k in no.split(",") if k}}
    return out


def food_line(key, rec):
    author, item = key
    yes, no = ",".join(sorted(rec["yes"])), ",".join(sorted(rec["no"]))
    return f'    {{ author={lua_str(author)}, item={item}, yes="{yes}", no="{no}" }},'


def fit_food(recs):
    """The kinds that fit every report: in all that ate it, in none that
    refused it. None when no pet ate it, empty when the reports clash."""
    yes, no = None, set()
    for rec in recs:
        if rec["yes"]:
            yes = set(rec["yes"]) if yes is None else yes & rec["yes"]
        no |= rec["no"]
    return None if yes is None else yes - no


def without_odd_one_out(by_author):
    """Reports that clash only because of one player: (that player, the kinds
    without them), else (None, None). Exactly one player must be to blame,
    with at least two others whose pets ate it. Never your own pets."""
    fits = []
    for odd in by_author:
        rest = [rec for author, rec in by_author.items() if author != odd]
        if odd != "maintainer" and sum(1 for rec in rest if rec["yes"]) >= 2:
            left = fit_food(rest)
            if left:
                fits.append((odd, left))
    return fits[0] if len(fits) == 1 else (None, None)


def combine_food(records):
    """Each food's kinds from everyone's pets: in every diet that ate it, in
    none that refused it. A food needs your own pets' word or two players'
    before it's bundled; foods whose reports don't fit together are held back,
    unless a single player is the only reason they don't. A player to blame
    for two foods or more isn't believed on any: one called all their food
    fruit, which held back four foods dozens agreed on and quietly turned a
    "fruit or fungus" into fruit.
    Returns ({itemID: [kinds]}, [held itemIDs])."""
    by_item = {}
    for (author, item), rec in records.items():
        by_item.setdefault(item, {})[author] = rec
    blamed = Counter()
    for by_author in by_item.values():
        left = fit_food(by_author.values())
        if left is not None and not left:
            blamed[without_odd_one_out(by_author)[0]] += 1
    wrong = {author for author, n in blamed.items() if author and n >= 2}
    by_item = {item: {a: rec for a, rec in by_author.items() if a not in wrong}
               for item, by_author in by_item.items()}
    kinds, held = {}, []
    for item, by_author in by_item.items():
        if "maintainer" not in by_author and len(by_author) < 2:
            continue
        left = fit_food(by_author.values())
        if left is None:
            continue
        left = left or without_odd_one_out(by_author)[1]
        if left:
            kinds[item] = sorted(left)
        else:
            held.append(item)
    return kinds, sorted(held)


def write_food_kinds_table(path, kinds):
    """FoodKinds.lua: each food's possible kinds, without who learned them."""
    lines = ["local _, ns = ...", "",
             "-- GENERATED by tools/build_bestiary.py from contributions/food/kinds.lua. Do not edit by hand.",
             "-- The kinds each food can be, learned from BeastScout players' pets:",
             "-- ns.FOOD_KINDS[itemID] = { kinds }. One kind means it's known for sure.",
             "ns.FOOD_KINDS = {"]
    for item in sorted(kinds):
        lines.append(f"    [{item}] = {{ " + ", ".join(lua_str(k) for k in kinds[item]) + " },")
    Path(path).write_text("\n".join(lines + ["}", ""]), encoding="utf-8", newline="\n")


DEFAULT_HANDBOOK = str(ROOT / "vendor" / "HuntersHandbook" / "BestiaryData.lua")


DEFAULT_TRAINING = str(ROOT / "vendor" / "HuntersHandbook" / "Data.lua")
TRAINING_BLOCK = re.compile(r'^    (?:\["([^"]+)"\]|(\w+)) = \{\n(.*?)^    \},?$', re.M | re.S)
RANK_ROW = re.compile(r'\{ rank=(\d+), level=(\d+|nil),\s*cost=(\d+|nil)')
# Hunter's Handbook's wording for "any family"; BeastScout falls back to its own family lists.
ANY_FAMILY_TEXT = ("many", "all ", "every")


def parse_training(path):
    """Hunter's Handbook's training guide: per ability, the families that can
    learn it and each rank's pet level and training point cost."""
    text = Path(path).read_text(encoding="utf-8")
    start = text.index("HH.TrainingAbilityData = {")
    end = text.index("\n}", start)
    abilities = {}
    for quoted, bare, body in TRAINING_BLOCK.findall(text[start:end]):
        name = (quoted or bare).replace("\\'", "'")
        families = re.search(r'families = "([^"]*)"', body)
        families = families.group(1) if families else ""
        if families.lower().startswith(ANY_FAMILY_TEXT):
            family_list = None
        else:
            family_list = [f.strip() for f in re.sub(r"\(.*?\)", "", families).split(",") if f.strip()]
        ranks = {}
        for rank, level, cost in RANK_ROW.findall(body):
            ranks[int(rank)] = (None if level == "nil" else int(level), None if cost == "nil" else int(cost))
        spell = re.search(r"iconSpellID = (\d+)", body)
        abilities[name] = {"families": family_list, "ranks": ranks,
                           "trainer": 'source = "trainer"' in body,
                           "spell": int(spell.group(1)) if spell else None}
    return abilities


def write_training(path, abilities):
    lines = [
        "local _, ns = ...",
        "",
        "-- GENERATED by tools/build_bestiary.py. Do not edit by hand.",
        "-- From Hunter's Handbook's training guide by Wood (GPLv3).",
        "-- ns.TRAINING[ability] = { families = { ... } or nil for any family,",
        "--     ranks = { [rank] = { petLevel, trainingPointCost } } (nil: none, e.g. passives),",
        "--     spell = a spell ID, used to look up the ability's name in the player's language }",
        "ns.TRAINING = {",
    ]
    for name in sorted(abilities):
        a = abilities[name]
        if a["trainer"]:
            continue  # trainer-taught (Growl, resistances): never learned from a beast
        fams = "nil" if a["families"] is None else "{ " + ", ".join(lua_str(f) for f in a["families"]) + " }"
        ranks = ", ".join(f"[{r}] = {{ {'nil' if lv is None else lv}, {'nil' if c is None else c} }}"
                          for r, (lv, c) in sorted(a["ranks"].items()))
        spell = f", spell = {a['spell']}" if a["spell"] else ""
        lines.append(f"    [{lua_str(name)}] = {{ families = {fams}, ranks = {{ {ranks} }}{spell} }},")
    Path(path).write_text("\n".join(lines + ["}", ""]), encoding="utf-8", newline="\n")


def build(contributions=DEFAULT_CONTRIBUTIONS, handbook_path=DEFAULT_HANDBOOK, out_dir=ROOT,
          training_path=DEFAULT_TRAINING, pet_stats_path=DEFAULT_PET_STATS, food_path=DEFAULT_FOOD_KINDS):
    # Sorted by issue number so "newest" means the latest submission.
    def order_key(p):
        m = re.search(r"(\d+)", Path(p).stem)
        return (int(m.group(1)) if m else 0, p)
    paths = sorted(glob.glob(contributions), key=order_key)

    handbook = parse_handbook(handbook_path)
    community = merge_contributions(paths, handbook)
    # Shares arrive in each player's game language ("Oso viejo de Vallefresno");
    # where the Hunter's Handbook knows the beast, its English name wins.
    for npc_id, b in community.items():
        if npc_id in handbook and handbook[npc_id].get("name"):
            b["name"] = handbook[npc_id]["name"]
    write_table(Path(out_dir) / "Community.lua", "COMMUNITY", [
        "BeastScout's own beast data, merged from players' shared observations.",
        "Checked before the Hunter's Handbook fallback. Sources: tame > lore.",
    ], community)

    write_table(Path(out_dir) / "Handbook.lua", "HANDBOOK", [
        "Fallback data from Hunter's Handbook by Wood (GPLv3):",
        "  https://www.curseforge.com/wow/addons/hunters-handbook",
    ], handbook)

    training = parse_training(training_path)
    write_training(Path(out_dir) / "Training.lua", training)

    stats = parse_pet_stats(pet_stats_path)
    write_pet_stats_table(Path(out_dir) / "PetStats.lua", stats)

    food, held_food = combine_food(parse_food_kinds(food_path))
    write_food_kinds_table(Path(out_dir) / "FoodKinds.lua", food)

    print(f"Community.lua: {len(community)} beasts from {len(paths)} contribution files")
    players = len({k[0] for k in stats})
    print(f"PetStats.lua:  {len(stats)} pet readings from {players} player{'' if players == 1 else 's'}")
    sure = sum(1 for k in food.values() if len(k) == 1)
    print(f"FoodKinds.lua: {len(food)} foods ({sure} of a known kind)"
          + (f", held back (reports disagree): {', '.join(map(str, held_food))}" if held_food else ""))
    print(f"Handbook.lua:  {len(handbook)} beasts")
    print(f"Training.lua:  {sum(1 for a in training.values() if not a['trainer'])} abilities")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--contributions", default=DEFAULT_CONTRIBUTIONS)
    ap.add_argument("--handbook", default=DEFAULT_HANDBOOK)
    ap.add_argument("--out-dir", default=str(ROOT))
    args = ap.parse_args()
    build(args.contributions, args.handbook, args.out_dir)


if __name__ == "__main__":
    main()

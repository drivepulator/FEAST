"""Makes Sources/App/Foods/usda.tsv from USDA FoodData Central SR Legacy (April 2018, public domain, CC0).

    python ml/usda.py            # downloads the 13 MB zip
    python ml/usda.py FILE.zip   # uses one you already have

One food per line: FDC id, name, then per 100 g: kcal, protein, carbs, fat, fibre, sugar, sodium (mg).
Empty means USDA has no value. Baby foods are left out.
"""
import io
import json
import pathlib
import sys
import urllib.request
import zipfile

URL = "https://fdc.nal.usda.gov/fdc-datasets/FoodData_Central_sr_legacy_food_json_2018-04.zip"
OUT = pathlib.Path(__file__).resolve().parent.parent / "Sources/App/Foods/usda.tsv"
# USDA nutrient numbers, in column order. The first four must be there.
NUTRIENTS = ["208", "203", "205", "204", "291", "269", "307"]


def main():
    if len(sys.argv) > 1:
        data = pathlib.Path(sys.argv[1]).read_bytes()
    else:
        data = urllib.request.urlopen(URL, timeout=120).read()
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        foods = next(iter(json.loads(z.read(z.namelist()[0])).values()))
    rows = []
    for f in foods:
        if (f.get("foodCategory") or {}).get("description") == "Baby Foods":
            continue
        values = {str(n["nutrient"].get("number")): n["amount"] for n in f["foodNutrients"] if "amount" in n}
        if not all(k in values for k in NUTRIENTS[:4]):
            continue
        name = " ".join(f["description"].split())
        rows.append((f["fdcId"], "\t".join([str(f["fdcId"]), name] + [f"{values[k]:g}" if k in values else "" for k in NUTRIENTS])))
    rows.sort()
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text("\n".join(r for _, r in rows) + "\n", encoding="utf-8", newline="\n")
    print(len(rows), "foods,", OUT.stat().st_size, "bytes")


if __name__ == "__main__":
    main()

"""Builds FEAST's food photo model.

    python ml/build.py                    # names + vectors + Core ML model
    python ml/build.py --refresh-lists    # also download Open Food Facts and Wikidata names again
    python ml/build.py --weights ml/out/feast-visual.pt   # use the image encoder from ml/finetune.py

What it makes, in Sources/App/FoodModel/:

- `food-vocab.json` and `food-vocab.bin`: every food name (English, Hebrew when known) and its text vector
  from the CLIP text encoder, averaged over a few sentence templates, length 1, float16.
- `FoodCLIP.mlpackage`: the CLIP image encoder as a Core ML ML program, float16. Input `image`, 256 x 256 RGB;
  the pixel scaling and normalisation are inside the model. Output `embedding`, length 1.

On the phone the photo's embedding is compared with every name vector, so a food is known as soon as its
name is in a list (ml/vocab/), with no retraining.

It also writes `Tests/FEASTTests/Resources/food-check.png` and `food-check.json` (a drawn test picture and
the PyTorch embedding of it); the tests check that Core ML on the simulator gives the same vector.
"""

import argparse
import csv
import io
import json
import math
import os
import re
import sys
import urllib.parse
import urllib.request

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
VOCAB = os.path.join(HERE, "vocab")
OUT = os.path.join(ROOT, "Sources", "App", "FoodModel")
TEST_RES = os.path.join(ROOT, "Tests", "FEASTTests", "Resources")

MODEL = "MobileCLIP2-S2"
PRETRAINED = "dfndr2b"
UA = "FEAST-ml-build/1.0"

TEMPLATES = [
    "a photo of {}, a type of food.",
    "a photo of {}.",
    "a close-up photo of {}.",
    "a photo of a serving of {}.",
    "{} on a table.",
]

OFF_URL = "https://raw.githubusercontent.com/openfoodfacts/openfoodfacts-server/main/taxonomies/food/categories.txt"

# Whole branches of the Open Food Facts taxonomy that are not something you'd photograph on a plate.
OFF_SKIP_ROOTS = {
    "open products facts", "open beauty facts", "open pet food facts", "non food products", "dietary supplements",
    "food additives", "specific products", "farming products", "baby foods", "pet food", "non-food products",
}
OFF_SKIP_BRANCH = {"wines", "beers", "spirits", "liqueurs", "ciders", "alcoholic beverages"}
# Names that describe a label, a diet or a process rather than how a food looks.
OFF_SKIP_WORDS = re.compile(
    r"\b(products?|foods?|based|organic|bio|dietary|supplements?|for (babies|infants|children|toddlers)|"
    r"infant|baby|free|without|no added|low|light|reduced|lowered|labell?ed|certified|aop|pdo|pgi|igp|dop|"
    r"protected|designation|origin|from concentrate|preparations?|mixes for|ingredients?|additives?|"
    r"unspecified|other|various|miscellaneous|fair trade|kosher|halal|vegan|vegetarian|plant-based|enriched|"
    r"fortified|instant|frozen|canned|dried|fresh|refrigerated|chilled|uht|pasteuri[sz]ed|sterili[sz]ed|"
    r"dehydrated|powdered|concentrated|industrial|homemade|artisan|traditional|festive|christmas|easter|compatible|"
    r"capsules?|pods?|tea-bags|sachets?|from|flavou?red|flavou?rs?|style|type)\b",
    re.I,
)

WIKIDATA_QUERY = """
SELECT DISTINCT ?item ?en ?he ?links WHERE {
  { ?item wdt:P31/wdt:P279* wd:Q746549 }
  UNION { ?item wdt:P31 wd:Q2095 } UNION { ?item wdt:P279 wd:Q2095 }
  UNION { ?item wdt:P279 wd:Q1364 } UNION { ?item wdt:P279 wd:Q11004 }
  UNION { ?item wdt:P279/wdt:P279? wd:Q40050 } UNION { ?item wdt:P279/wdt:P279? wd:Q10943 }
  UNION { ?item wdt:P279/wdt:P279? wd:Q7802 } UNION { ?item wdt:P279/wdt:P279? wd:Q13276 }
  ?item wikibase:sitelinks ?links .
  FILTER(?links >= 8)
  ?item rdfs:label ?en FILTER(lang(?en) = "en")
  OPTIONAL { ?item rdfs:label ?he FILTER(lang(?he) = "he") }
}
"""
WIKI_SKIP = re.compile(r"\b(of|in|cuisine|culture|list|history|festival|day|street food|industry|brand)\b", re.I)


# --------------------------------------------------------------------------------------------- names


def fetch(url, data=None, headers=None):
    req = urllib.request.Request(url, data=data, headers={"User-Agent": UA, **(headers or {})})
    with urllib.request.urlopen(req, timeout=300) as r:
        return r.read().decode("utf-8")


def clean(s):
    s = re.sub(r"\s+", " ", s.replace("_", " ")).strip()
    return s


def key(en):
    return re.sub(r"[^a-z0-9À-ɏ]+", " ", en.lower()).strip()


def read_tsv(path):
    rows = []
    for line in open(path, encoding="utf-8"):
        line = line.rstrip("\n")
        if not line.strip() or line.startswith("#"):
            continue
        parts = line.split("\t")
        en = clean(parts[0])
        he = clean(parts[1]) if len(parts) > 1 and parts[1].strip() else None
        rows.append((en, he))
    return rows


def write_tsv(path, rows, header):
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(f"# {header}\n")
        for en, he in rows:
            f.write(f"{en}\t{he or ''}\n")


def off_categories(text):
    """Open Food Facts category names (English, Hebrew when the taxonomy has it) worth recognising."""
    blocks, cur = [], []
    for line in text.splitlines():
        if not line.strip():
            if cur:
                blocks.append(cur)
                cur = []
        elif not line.startswith("#"):
            cur.append(line)
    if cur:
        blocks.append(cur)

    entries = []
    for b in blocks:
        names, parents = {}, []
        for line in b:
            if line.startswith("<"):
                p = line[1:].strip()
                parents.append((p.split(":", 1)[1] if re.match(r"^[a-z]{2}:", p) else p).strip().lower())
                continue
            m = re.match(r"^([a-z]{2}):\s*(.*)$", line)
            if m:
                names[m.group(1)] = [s.strip() for s in m.group(2).split(",") if s.strip()]
        if names.get("en"):
            entries.append((names, parents))

    index = {}
    for i, (names, _) in enumerate(entries):
        for s in names["en"]:
            index.setdefault(s.lower(), i)
    parents = {i: [index[p] for p in ps if p in index] for i, (_, ps) in enumerate(entries)}

    def ancestors(i):
        seen, stack = set(), [i]
        while stack:
            j = stack.pop()
            for p in parents[j]:
                if p not in seen:
                    seen.add(p)
                    stack.append(p)
        return seen

    rows = []
    for i, (names, _) in enumerate(entries):
        en = clean(names["en"][0])
        anc = ancestors(i)
        anc_names = {entries[a][0]["en"][0].lower() for a in anc}
        roots = {entries[a][0]["en"][0].lower() for a in anc | {i} if not parents[a]}
        if (roots | anc_names) & OFF_SKIP_ROOTS:
            continue
        # Keep "wines", "beers" themselves; drop their thousands of appellations and styles.
        if anc_names & OFF_SKIP_BRANCH:
            continue
        if OFF_SKIP_WORDS.search(en) or " and " in en.lower() or len(en) > 40 or len(en) < 3:
            continue
        if re.search(r"\d|%|\(|/", en) or not re.search(r"[a-z]", en):
            continue
        he = clean(names["he"][0]) if names.get("he") else None
        rows.append((en.lower(), he))
    return rows


def wikidata_dishes():
    body = urllib.parse.urlencode({"query": WIKIDATA_QUERY}).encode()
    text = fetch("https://query.wikidata.org/sparql", data=body,
                 headers={"Accept": "text/csv", "Content-Type": "application/x-www-form-urlencoded"})
    best = {}
    for row in csv.DictReader(io.StringIO(text)):
        en = clean(re.sub(r"\s+as (a )?food$", "", row["en"], flags=re.I))
        if WIKI_SKIP.search(en) or len(en) > 40 or re.search(r"\d|\(", en):
            continue
        k = key(en)
        links = int(row["links"])
        if k not in best or links > best[k][2]:
            he = clean(re.sub(r"\s*\(.*?\)", "", row["he"])) or None
            best[k] = (en.lower() if en[:1].isupper() and en[1:2].islower() and " " not in en else en, he, links)
    return sorted([(en, he) for en, he, _ in best.values()], key=lambda r: r[0].lower())


def builtin_foods():
    src = open(os.path.join(ROOT, "Sources", "FeastKit", "BuiltinFoods.swift"), encoding="utf-8").read()
    return [(en.lower(), he) for en, he in re.findall(r'\bf\("([^"]+)",\s*"([^"]+)"', src)]


def all_names(refresh):
    off_path = os.path.join(VOCAB, "off-categories.tsv")
    wiki_path = os.path.join(VOCAB, "wikidata-dishes.tsv")
    if refresh or not os.path.exists(off_path):
        print("Downloading Open Food Facts categories…")
        write_tsv(off_path, off_categories(fetch(OFF_URL)),
                  "English<TAB>Hebrew. Open Food Facts categories (ODbL), filtered by ml/build.py --refresh-lists.")
    if refresh or not os.path.exists(wiki_path):
        print("Downloading Wikidata dishes and foods…")
        write_tsv(wiki_path, wikidata_dishes(),
                  "English<TAB>Hebrew. Dishes and foods from Wikidata (CC0) on 8+ Wikipedias, from ml/build.py --refresh-lists.")

    sources = [
        builtin_foods(),
        read_tsv(os.path.join(VOCAB, "extra.tsv")),
        read_tsv(os.path.join(VOCAB, "food101.txt")),
        read_tsv(wiki_path),
        read_tsv(off_path),
    ]
    out, seen = [], {}
    for rows in sources:
        for en, he in rows:
            k = key(en)
            if not k:
                continue
            if k in seen:
                if he and not out[seen[k]]["he"]:
                    out[seen[k]]["he"] = he
                continue
            seen[k] = len(out)
            out.append({"en": en, "he": he})
    return out


# --------------------------------------------------------------------------------------------- model


def load_model(weights=None, name=MODEL, pretrained=PRETRAINED):
    import open_clip
    import torch
    from timm.utils import reparameterize_model

    model, _, preprocess = open_clip.create_model_and_transforms(name, pretrained=pretrained)
    tokenizer = open_clip.get_tokenizer(name)
    if weights:
        state = torch.load(weights, map_location="cpu")
        model.visual.load_state_dict(state)
        print(f"Image encoder from {weights}")
    model.eval()
    model = reparameterize_model(model)
    norm = next(t for t in preprocess.transforms if type(t).__name__ == "Normalize")
    return model, tokenizer, norm.mean, norm.std


def text_vectors(model, tokenizer, names, batch=256):
    import torch
    from tqdm import tqdm

    out = np.zeros((len(names), model.text_projection.shape[1] if hasattr(model, "text_projection") and model.text_projection is not None else 512), np.float32)
    with torch.no_grad():
        for i in tqdm(range(0, len(names), batch), desc="Text vectors"):
            chunk = names[i:i + batch]
            acc = None
            for t in TEMPLATES:
                e = model.encode_text(tokenizer([t.format(n) for n in chunk]))
                e = e / e.norm(dim=-1, keepdim=True)
                acc = e if acc is None else acc + e
            acc = acc / acc.norm(dim=-1, keepdim=True)
            out[i:i + len(chunk)] = acc.numpy()
    return out


class ImageEncoder:
    """Pixels 0–1 in (Core ML's image input scales 0–255 by 1/255), unit-length embedding out."""

    @staticmethod
    def wrap(model, mean, std):
        import torch

        class Wrapped(torch.nn.Module):
            def __init__(self):
                super().__init__()
                self.visual = model.visual
                self.register_buffer("mean", torch.tensor(mean, dtype=torch.float32).view(1, 3, 1, 1))
                self.register_buffer("std", torch.tensor(std, dtype=torch.float32).view(1, 3, 1, 1))

            def forward(self, x):
                e = self.visual((x - self.mean) / self.std)
                return e / e.norm(dim=-1, keepdim=True)

        return Wrapped().eval()


def check_image(size=256):
    """A drawn picture (no photo licence needed): a plate, two coloured blobs and stripes."""
    yy, xx = np.mgrid[0:size, 0:size].astype(np.float32) / size
    img = np.zeros((size, size, 3), np.float32)
    img[..., 0] = 0.55 + 0.3 * xx
    img[..., 1] = 0.35 + 0.2 * yy
    img[..., 2] = 0.25
    plate = (xx - 0.5) ** 2 + (yy - 0.5) ** 2 < 0.16
    img[plate] = [0.95, 0.95, 0.92]
    for cx, cy, r, c in [(0.42, 0.45, 0.12, (0.9, 0.75, 0.2)), (0.6, 0.58, 0.1, (0.75, 0.15, 0.1))]:
        img[(xx - cx) ** 2 + (yy - cy) ** 2 < r * r] = c
    img[(np.sin(xx * 60) > 0.6) & ~plate] *= 0.7
    return (img * 255).round().clip(0, 255).astype(np.uint8)


def convert(model, mean, std, path, compressed=False):
    import coreml_shim
    coreml_shim.install()
    import coremltools as ct
    import torch

    wrapped = ImageEncoder.wrap(model, mean, std)
    example = torch.rand(1, 3, 256, 256)
    traced = torch.jit.trace(wrapped, example)
    pipeline = keep_scales_pipeline() if compressed else ct.PassPipeline.DEFAULT
    mlmodel = ct.convert(
        traced,
        pass_pipeline=pipeline,
        inputs=[ct.ImageType(name="image", shape=(1, 3, 256, 256), scale=1 / 255.0, bias=[0, 0, 0],
                             color_layout=ct.colorlayout.RGB)],
        outputs=[ct.TensorType(name="embedding")],
        convert_to="mlprogram",
        compute_precision=ct.precision.FLOAT16,
        minimum_deployment_target=ct.target.iOS17,
    )
    if compressed:
        mlmodel = palettize_unique(mlmodel)
    mlmodel.short_description = "FEAST food photo encoder (MobileCLIP image tower). Unit-length embedding."
    mlmodel.author = "FEAST, from Apple MobileCLIP (open_clip)"
    if os.path.exists(path):
        import shutil
        shutil.rmtree(path)
    mlmodel.save(path)
    return wrapped


def keep_scales_pipeline():
    """The default passes without the three that would fold a compressed layer's "× channel scale" multiply back
    into its weights and undo the lookup tables."""
    import coremltools as ct

    pipeline = ct.PassPipeline.DEFAULT
    pipeline.remove_passes(["common::fuse_conv_scale", "common::fuse_elementwise_to_batchnorm",
                            "common::fuse_conv_batchnorm"])
    return pipeline


def palettize_unique(mlmodel):
    """Stores every weight that compress.py turned into a table (256 or fewer distinct values) as a Core ML
    lookup table. "unique" mode only repacks: the values stay exactly as they are. Same as
    coremltools.optimize.coreml.palettize_weights, but converting back with keep_scales_pipeline()."""
    from coremltools.converters.mil.converter import mil_convert
    from coremltools.converters.mil.mil.passes.graph_pass import PassOption
    from coremltools.converters.mil.mil.passes.pass_registry import PASS_REGISTRY
    from coremltools.models import utils as model_utils
    from coremltools.optimize.coreml import OpPalettizerConfig, OptimizationConfig

    names = []
    for fn in mlmodel._mil_program.functions.values():
        for op in fn.operations:
            if op.op_type == "const" and op.val.val is not None and np.size(op.val.val) >= 2048                     and len(np.unique(op.val.val)) <= 256:
                names.append(op.name)
    print(f"{len(names)} weights stored as tables")
    config = OptimizationConfig(op_name_configs={n: OpPalettizerConfig(mode="unique", weight_threshold=2048) for n in names})
    palettizer = PASS_REGISTRY["compression::palettize_weights"]
    palettizer.set_options([PassOption("config", config), PassOption("joint_compression", False)])
    spec = mlmodel.get_spec()
    prog = model_utils._apply_graph_pass(mlmodel, palettizer, spec_version=spec.specificationVersion,
                                         skip_model_load=True, return_pymil_prog=True)
    return mil_convert(prog, convert_to="mlprogram", convert_from="milinternal",
                       specification_version=spec.specificationVersion, compute_units=mlmodel.compute_unit,
                       model_description=spec.description, skip_model_load=True, pass_pipeline=keep_scales_pipeline())


def write_vocab(names, vecs, scale, model_id, bits):
    """`food-vocab.bin`: float16 rows, or with bits 8 int8 rows (each scaled to its largest value) followed
    by one float16 scale per row."""
    header = {"model": model_id, "dim": int(vecs.shape[1]), "scale": round(scale, 3), "bits": bits,
              "names": [{"en": n["en"], **({"he": n["he"]} if n["he"] else {})} for n in names]}
    with open(os.path.join(OUT, "food-vocab.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump(header, f, ensure_ascii=False, separators=(",", ":"))
    path = os.path.join(OUT, "food-vocab.bin")
    if bits == 8:
        from compress import dequantize_rows, quantize_rows
        q, s = quantize_rows(vecs, 8)
        with open(path, "wb") as f:
            f.write(q.tobytes())
            f.write(s.astype("<f2").tobytes())
        return dequantize_rows(q, s)
    vecs.astype("<f2").tofile(path)
    return vecs


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--refresh-lists", action="store_true", help="download Open Food Facts and Wikidata names again")
    ap.add_argument("--weights", help="image encoder state dict from ml/finetune.py")
    ap.add_argument("--names-only", action="store_true", help="just build and print the name list")
    ap.add_argument("--skip-coreml", action="store_true", help="only rebuild the name vectors")
    ap.add_argument("--plan", help="compression plan from ml/compress.py (also picks the model)")
    ap.add_argument("--vocab-bits", type=int, choices=(8, 16), default=8)
    args = ap.parse_args()

    names = all_names(args.refresh_lists)
    print(f"{len(names)} names, {sum(1 for n in names if n['he'])} with Hebrew")
    if args.names_only:
        return

    import torch
    torch.set_grad_enabled(False)
    plan = json.load(open(args.plan, encoding="utf-8")) if args.plan else None
    name, pretrained = plan["model"].split() if plan else (MODEL, PRETRAINED)
    model, tokenizer, mean, std = load_model(args.weights, name, pretrained)
    os.makedirs(OUT, exist_ok=True)

    vecs = text_vectors(model, tokenizer, [n["en"] for n in names])
    scale = float(model.logit_scale.exp())
    vecs = write_vocab(names, vecs, scale, f"{name} {pretrained}", args.vocab_bits)
    print(f"Wrote {len(names)} x {vecs.shape[1]} vectors, {args.vocab_bits} bits (scale {scale:.1f})")

    if args.skip_coreml:
        return
    if plan:
        from compress import compress_
        compress_(model.visual, plan["layers"], wrap=True)
        print(f"Compressed per {args.plan}: {plan['label']}")
    wrapped = convert(model, mean, std, os.path.join(OUT, "FoodCLIP.mlpackage"), compressed=bool(plan))
    print("Wrote FoodCLIP.mlpackage")

    # Reference for the tests: the drawn picture and its embedding from PyTorch.
    from PIL import Image
    os.makedirs(TEST_RES, exist_ok=True)
    pixels = check_image()
    Image.fromarray(pixels).save(os.path.join(TEST_RES, "food-check.png"))
    x = torch.from_numpy(pixels).permute(2, 0, 1)[None].float() / 255.0
    emb = wrapped(x)[0].numpy()
    top = np.argsort(-(vecs @ emb))[:5]
    with open(os.path.join(TEST_RES, "food-check.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump({"embedding": [round(float(v), 5) for v in emb], "top": [names[i]["en"] for i in top]}, f)
    print("Test picture's top names:", [names[i]["en"] for i in top])


if __name__ == "__main__":
    sys.path.insert(0, HERE)
    main()

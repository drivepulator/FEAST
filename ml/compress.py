"""Makes the food model smaller and measures what that costs.

    python ml/compress.py --weights ml/out/feast-visual.pt            # sizes and scores, writes the plan
    python ml/build.py --weights ml/out/feast-visual.pt --plan ml/compress-plan.json

Image encoder: palettization, the only lookup-table compression Core ML has on iOS 17 (one table per tensor,
2, 4, 6 or 8 bits). Weights after MobileCLIP's branch folding have channels of very different size, so one
table per tensor fails (8 bits: 43 % on Food-101). Here every conv and linear weight is split into a weight
with each output channel scaled to -1…1, which gets the table, and a float16 scale per channel, applied by a
multiply after the layer. Same maths, and Core ML on iOS 17 can run it.

How many bits each layer gets: each layer alone is cut to 4 bits and the change in the image embedding is
measured on 128 test photos (its sensitivity). The least sensitive layers per value go to 2 or 4 bits first,
the rest stay at 6 or 8, and plans of growing compression are scored on the two test sets. The smallest plan
that keeps `--keep` (90 %) of the uncompressed scores, with `--margin` points to spare, is written to the plan
file, which build.py follows. The kept weights are exactly the ones scored here: build.py stores them with
coremltools' "unique" palettizer, which only repacks values.

Name vectors: each row scaled to its largest value and rounded to 8 bits (`food-vocab.json` "bits": 8).

Scored like finetune.py: top-1 on 50 Food-101 test photos per dish and on the 178 Food Vision 199 foods that
aren't Food-101's. The photos are decoded once into ml-cache/evalcache.pt.
"""

import argparse
import json
import os
import sys

import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

MIN_ELEMENTS = 2048
PLAN = os.path.join(HERE, "compress-plan.json")


# --------------------------------------------------------------------------------------------- weights


@torch.no_grad()
def kmeans_1d(w, k, iters=150):
    """Lloyd's k-means on a flat tensor: quantile start, nearest centre by sorted midpoints. Deterministic."""
    x = w.flatten().float()
    if x.unique().numel() <= k:
        return w.half().to(w.dtype)
    step = max(1, x.numel() // 1_000_000)
    c = torch.quantile(x[::step], torch.linspace(0, 1, k, device=x.device)).unique()
    for _ in range(iters):
        idx = torch.bucketize(x, (c[1:] + c[:-1]) / 2)
        sums = torch.zeros_like(c).scatter_add_(0, idx, x)
        counts = torch.zeros_like(c).scatter_add_(0, idx, torch.ones_like(x))
        new = torch.where(counts > 0, sums / counts.clamp(min=1), c).sort()[0]
        done = (new - c).abs().max() <= 1e-6 * (c[-1] - c[0])
        c = new
        if done:
            break
    c = c.half().float().unique()  # the table is stored as float16
    idx = torch.bucketize(x, (c[1:] + c[:-1]) / 2)
    return c[idx].view_as(w).to(w.dtype)


def channel_scale(w):
    """Largest |value| of each output channel (dim 0), as float16, so the table only has to cover -1…1."""
    s = w.abs().flatten(1).amax(1)
    # Empty channels get 1; tiny ones stay above float16's smallest normal number, so no scale is ever 0.
    return torch.where(s == 0, torch.ones_like(s), s).clamp(min=2 ** -14).half().float()


def targets(module, min_elements=MIN_ELEMENTS):
    """(name, layer) for every conv and linear layer whose weight is big enough to compress."""
    return [(n, m) for n, m in module.named_modules()
            if isinstance(m, (nn.Conv2d, nn.Linear)) and m.weight.numel() >= min_elements]


class Scaled(nn.Module):
    """A conv or linear layer with a -1…1 weight, then × the channel scale, then + the bias."""

    def __init__(self, layer, scale):
        super().__init__()
        self.layer = layer
        self.bias = layer.bias
        layer.bias = None
        self.register_buffer("scale", scale)

    def forward(self, x):
        y = self.layer(x)
        shape = (1, -1, 1, 1) if isinstance(self.layer, nn.Conv2d) else (-1,)
        y = y * self.scale.view(shape).to(y.dtype)
        return y if self.bias is None else y + self.bias.view(shape)


@torch.no_grad()
def compress_(module, plan, wrap=False):
    """In place. plan = {layer name: bits}. With wrap, layers become Scaled (for export); without, the
    weight is just replaced by table value × scale (for scoring). Both compute the same thing."""
    layers = dict(targets(module))
    for name, bits in plan.items():
        if bits >= 16:
            continue
        m = layers[name]
        w = m.weight.data.float()
        s = channel_scale(w)
        shape = (-1,) + (1,) * (w.ndim - 1)
        wn = kmeans_1d(w / s.view(shape), 1 << bits)
        if wrap:
            m.weight.data.copy_(wn)
            parent = module.get_submodule(name.rsplit(".", 1)[0]) if "." in name else module
            setattr(parent, name.rsplit(".", 1)[-1], Scaled(m, s))
        else:
            m.weight.data.copy_(wn * s.view(shape))


def image_mb(module, plan):
    layers = dict(targets(module))
    total = sum(p.numel() for p in module.parameters()) * 2
    for name, bits in plan.items():
        if bits < 16:
            n = layers[name].weight.numel()
            total += n * bits / 8 + layers[name].weight.shape[0] * 2 - n * 2
    return total / 1e6


# --------------------------------------------------------------------------------------------- names


def quantize_rows(v, bits=8):
    """Each row scaled to its largest value, rounded to signed `bits` bits. Returns (int8 values, scales)."""
    levels = (1 << (bits - 1)) - 1
    scale = np.abs(v).max(axis=1, keepdims=True) / levels
    scale[scale == 0] = 1
    scale = scale.astype(np.float16).astype(np.float32)
    q = np.clip(np.round(v / scale), -levels, levels).astype(np.int8)
    return q, scale[:, 0]


def dequantize_rows(q, scale):
    v = q.astype(np.float32) * scale[:, None]
    return v / np.linalg.norm(v, axis=1, keepdims=True)


# --------------------------------------------------------------------------------------------- scoring


def eval_cache(path, fv199):
    if os.path.exists(path):
        return torch.load(path)
    from datasets import load_dataset
    from torchvision import transforms as T
    from finetune import unseen_set

    tf = T.Compose([T.Resize(256, interpolation=T.InterpolationMode.BILINEAR), T.CenterCrop(256), T.PILToTensor()])
    food = load_dataset("ethz/food101")
    names = [n.replace("_", " ") for n in food["train"].features["label"].names]
    labels = np.array(food["validation"]["label"])
    pick = np.concatenate([np.where(labels == c)[0][:50] for c in range(len(names))])
    val = food["validation"].select(pick.tolist())
    x101 = torch.stack([tf(r["image"].convert("RGB")) for r in val])
    y101 = torch.tensor([r["label"] for r in val])
    unseen_names, unseen = unseen_set(fv199, names, tf)
    xs, ys = zip(*[unseen[i] for i in range(len(unseen))])
    data = {"food101": (names, x101, y101), "unseen": (unseen_names, torch.stack(xs), torch.tensor(ys))}
    torch.save(data, path)
    return data


@torch.no_grad()
def embed(visual, x, device, mean, std):
    visual.eval()
    m = torch.tensor(mean, device=device).view(1, 3, 1, 1)
    s = torch.tensor(std, device=device).view(1, 3, 1, 1)
    out = [F.normalize(visual((x[i:i + 128].to(device).float() / 255 - m) / s).float(), dim=-1).cpu()
           for i in range(0, len(x), 128)]
    return torch.cat(out)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--weights", help="image encoder from finetune.py")
    ap.add_argument("--model", default=None)
    ap.add_argument("--pretrained", default=None)
    ap.add_argument("--keep", type=float, default=0.90, help="share of the uncompressed scores to keep")
    ap.add_argument("--margin", type=float, default=0.5, help="points to spare above that, for test-set noise")
    ap.add_argument("--reference", help="scores to keep a share of, 'food101,other' (default: this model uncompressed)")
    ap.add_argument("--plan", default=PLAN)
    cache_root = os.path.join(os.path.dirname(os.path.dirname(HERE)), "ml-cache")
    ap.add_argument("--fv199", default=os.path.join(cache_root, "fv199"))
    args = ap.parse_args()

    import open_clip
    from timm.utils import reparameterize_model
    from build import MODEL, PRETRAINED, TEMPLATES

    device = "cuda" if torch.cuda.is_available() else "cpu"
    model_name, pretrained = args.model or MODEL, args.pretrained or PRETRAINED
    data = eval_cache(os.path.join(cache_root, "evalcache.pt"), args.fv199)

    model, _, pre = open_clip.create_model_and_transforms(model_name, pretrained=pretrained)
    tok = open_clip.get_tokenizer(model_name)
    norm = next(t for t in pre.transforms if type(t).__name__ == "Normalize")
    if args.weights:
        model.visual.load_state_dict(torch.load(args.weights, map_location="cpu"))
        print("Image encoder from", args.weights)
    model = reparameterize_model(model.eval()).to(device)
    visual = model.visual

    heads = {}
    with torch.no_grad():
        for k, (names, _, _) in data.items():
            acc = 0
            for t in TEMPLATES:
                acc = acc + F.normalize(model.encode_text(tok([t.format(n) for n in names]).to(device)).float(), dim=-1)
            h = F.normalize(acc, dim=-1).cpu().numpy()
            heads[k] = torch.from_numpy(dequantize_rows(*quantize_rows(h))).float()  # names ship as 8 bits

    original = {k: v.clone() for k, v in visual.state_dict().items()}
    layers = targets(visual)

    def score(plan):
        visual.load_state_dict(original)
        compress_(visual, plan)
        out = []
        for k, (_, x, y) in data.items():
            out.append(((embed(visual, x, device, norm.mean, norm.std) @ heads[k].T).argmax(-1) == y).float().mean().item())
        return out

    base = score({})
    ref_scores = [float(v) for v in args.reference.split(",")] if args.reference else base
    need = [b * args.keep + args.margin / 100 for b in ref_scores]
    print(f"{model_name}: {len(layers)} layers to compress, {image_mb(visual, {}):.1f} MB uncompressed, "
          f"Food-101 {base[0]:.1%}, other foods {base[1]:.1%}; need {need[0]:.1%} and {need[1]:.1%}\n")

    # Sensitivity: each layer alone at each table size, as the drop in embedding similarity on 128 photos.
    probe = torch.cat([data["food101"][1][::80], data["unseen"][1][::80]])[:128]
    ref = embed(visual, probe, device, norm.mean, norm.std)
    tiers = [16, 8, 6, 4, 2]
    sens = {}
    for name, m in layers:
        sens[name] = {16: 0.0}
        for bits in tiers[1:]:
            visual.load_state_dict(original)
            compress_(visual, {name: bits})
            sens[name][bits] = 1 - (embed(visual, probe, device, norm.mean, norm.std) * ref).sum(-1).mean().item()
    visual.load_state_dict(original)
    sizes = {n: m.weight.numel() for n, m in layers}

    # Greedy path from everything at 16 bits: each step moves one layer one table size down, the step that
    # saves the most bytes per unit of harm first. Snapshots along the way are the candidate plans.
    plan = {n: 16 for n in sizes}
    snapshots, marks = [], [x for x in np.arange(image_mb(visual, plan), 0, -0.5)]
    while True:
        best, best_ratio = None, -1.0
        for n, bits in plan.items():
            if bits == tiers[-1]:
                continue
            nxt = tiers[tiers.index(bits) + 1]
            harm = max(sens[n][nxt] - sens[n][bits], 1e-7)
            ratio = sizes[n] * (bits - nxt) / harm
            if ratio > best_ratio:
                best, best_ratio = (n, nxt), ratio
        if best is None:
            break
        plan[best[0]] = best[1]
        mb = image_mb(visual, plan)
        while marks and mb <= marks[0]:
            snapshots.append((mb, dict(plan)))
            marks.pop(0)

    print("bits per layer              image MB  Food-101  other foods")
    candidates, scored = [], {}

    def check(i):
        if i not in scored:
            mb, plan = snapshots[i]
            s = score(plan)
            ok = s[0] >= need[0] and s[1] >= need[1]
            counts = {b: sum(1 for v in plan.values() if v == b) for b in tiers}
            label = " ".join(f"{b}:{c}" for b, c in counts.items() if c)
            print(f"{label:<27} {mb:>8.1f}  {s[0]:>8.1%}  {s[1]:>11.1%}{'  ok' if ok else ''}", flush=True)
            candidates.append((mb, label, plan, s, ok))
            scored[i] = ok
        return scored[i]

    # Scores fall along the path, so binary-search the last snapshot that keeps enough, then try the next few
    # in case the test sets' noise put one just over the line.
    lo, hi = 0, len(snapshots) - 1
    if check(lo):
        while lo < hi:
            mid = (lo + hi + 1) // 2
            if check(mid):
                lo = mid
            else:
                hi = mid - 1
        for i in range(lo + 1, min(lo + 4, len(snapshots))):
            check(i)
    good = [c for c in candidates if c[4]]
    if not good:
        print("\nNo plan keeps enough; nothing written.")
        return
    mb, label, plan, s, _ = min(good, key=lambda c: c[0])
    with open(args.plan, "w", encoding="utf-8", newline="\n") as f:
        json.dump({"model": f"{model_name} {pretrained}", "weights": os.path.basename(args.weights or ""),
                   "label": label, "image_mb": round(mb, 1), "food101": round(s[0], 4), "other": round(s[1], 4),
                   "uncompressed": [round(b, 4) for b in base], "reference": ref_scores, "layers": plan}, f, indent=1)
    print(f"\nSmallest that keeps {args.keep:.0%}: {label}, {mb:.1f} MB, Food-101 {s[0]:.1%}, other {s[1]:.1%} -> {args.plan}")


if __name__ == "__main__":
    main()
    sys.stdout.flush()
    os._exit(0)  # the ROCm runtime on Windows can hang while shutting down

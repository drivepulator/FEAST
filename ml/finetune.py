"""Optional: sharpens the image encoder on Food-101, then averages it with the original so it still knows
every other food (WiSE-FT, Wortsman et al. 2022).

    python ml/finetune.py                  # train, evaluate, write ml/out/feast-visual.pt
    python ml/build.py --weights ml/out/feast-visual.pt

How: the text vectors of the 101 Food-101 names, made by the original text encoder, are a fixed classifier,
and only the image encoder learns (cross-entropy, a few epochs, small learning rate). Because the text side
never changes, the image encoder stays in the same space as every name in ml/vocab/. Then each weight is
averaged with the original (`--alpha`, 0 = original, 1 = fine-tuned): the fine-tuned model alone gains on
Food-101 but forgets a little of everything else; the average keeps most of the gain and loses nothing.

Checked on two test sets: Food-101 (the 101 trained foods) and the classes of Food Vision 199 that are not in
Food-101 (98 foods the training never saw). The alpha with the best mean of the two is saved.

Needs a GPU (NVIDIA CUDA or AMD ROCm PyTorch); see ml/README.md. Datasets are downloaded by Hugging Face
`datasets` into its cache (set HF_HOME to move it).
"""

import argparse
import copy
import math
import os
import sys
import time

import numpy as np
import torch
import torch.nn.functional as F

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from build import MODEL, PRETRAINED, TEMPLATES, key  # noqa: E402


def class_head(model, tokenizer, names, device):
    with torch.no_grad():
        acc = 0
        for t in TEMPLATES:
            e = model.encode_text(tokenizer([t.format(n) for n in names]).to(device)).float()
            acc = acc + F.normalize(e, dim=-1)
        return F.normalize(acc, dim=-1)


def transforms(mean, std, train):
    from torchvision import transforms as T
    if train:
        return T.Compose([
            T.RandomResizedCrop(256, scale=(0.4, 1.0), interpolation=T.InterpolationMode.BICUBIC),
            T.RandomHorizontalFlip(),
            T.ColorJitter(0.2, 0.2, 0.2, 0.02),
            T.ToTensor(), T.Normalize(mean, std),
        ])
    return T.Compose([
        T.Resize(256, interpolation=T.InterpolationMode.BILINEAR), T.CenterCrop(256),
        T.ToTensor(), T.Normalize(mean, std),
    ])


class HFImages(torch.utils.data.Dataset):
    def __init__(self, ds, tf):
        self.ds, self.tf = ds, tf

    def __len__(self):
        return len(self.ds)

    def __getitem__(self, i):
        row = self.ds[i]
        return self.tf(row["image"].convert("RGB")), row["label"]


class FolderImages(torch.utils.data.Dataset):
    def __init__(self, items, tf):
        self.items, self.tf = items, tf

    def __len__(self):
        return len(self.items)

    def __getitem__(self, i):
        from PIL import Image
        path, label = self.items[i]
        return self.tf(Image.open(path).convert("RGB")), label


def unseen_set(root, food101_names, tf):
    """Food Vision 199 test images of the classes Food-101 doesn't have."""
    known = {key(n) for n in food101_names}
    classes = sorted(c for c in os.listdir(os.path.join(root, "test")) if key(c.replace("_", " ")) not in known)
    items = []
    for i, c in enumerate(classes):
        d = os.path.join(root, "test", c)
        items += [(os.path.join(d, f), i) for f in sorted(os.listdir(d)) if f.lower().endswith((".jpg", ".jpeg", ".png"))]
    return [c.replace("_", " ") for c in classes], FolderImages(items, tf)


@torch.no_grad()
def accuracy(visual, head, loader, device):
    visual.eval()
    right = total = 0
    for x, y in loader:
        with torch.autocast("cuda", dtype=torch.bfloat16):
            e = visual(x.to(device, non_blocking=True))
        pred = (F.normalize(e.float(), dim=-1) @ head.T).argmax(-1).cpu()
        right += (pred == y).sum().item()
        total += len(y)
    return right / total


def mix(original, tuned, alpha):
    return {k: (v if not v.is_floating_point() else (1 - alpha) * v + alpha * tuned[k]) for k, v in original.items()}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--epochs", type=float, default=2)
    ap.add_argument("--batch", type=int, default=64)
    ap.add_argument("--lr", type=float, default=1e-5)
    ap.add_argument("--workers", type=int, default=6)
    ap.add_argument("--alphas", default="0.3,0.5,0.7", help="averaging weights to try")
    ap.add_argument("--eval-per-class", type=int, default=50, help="Food-101 test images per class to score")
    ap.add_argument("--fv199", default=os.path.join(os.path.dirname(os.path.dirname(HERE)), "ml-cache", "fv199"),
                    help="folder with Food Vision 199's test/ (huggingface mrdbourke/food_vision_199_classes)")
    ap.add_argument("--model", default=MODEL)
    ap.add_argument("--pretrained", default=PRETRAINED)
    ap.add_argument("--eval-only", action="store_true", help="only score the original model")
    ap.add_argument("--out", default=os.path.join(HERE, "out", "feast-visual.pt"))
    args = ap.parse_args()

    import open_clip
    from datasets import load_dataset

    device = "cuda"
    assert torch.cuda.is_available(), "No GPU found (install CUDA or ROCm PyTorch, see ml/README.md)"
    print("GPU:", torch.cuda.get_device_name(0))
    torch.manual_seed(0)

    model, _, preprocess = open_clip.create_model_and_transforms(args.model, pretrained=args.pretrained)
    tokenizer = open_clip.get_tokenizer(args.model)
    norm = next(t for t in preprocess.transforms if type(t).__name__ == "Normalize")
    model = model.to(device).eval()

    food = load_dataset("ethz/food101")
    names = [n.replace("_", " ") for n in food["train"].features["label"].names]
    head = class_head(model, tokenizer, names, device)
    unseen_names, unseen = unseen_set(args.fv199, names, transforms(norm.mean, norm.std, False))
    unseen_head = class_head(model, tokenizer, unseen_names, device)
    scale = model.logit_scale.exp().item()
    visual = model.visual
    del model  # only the image encoder trains

    # A fixed, class-balanced slice of the Food-101 test set keeps evaluation quick.
    labels = np.array(food["validation"]["label"])
    pick = np.concatenate([np.where(labels == c)[0][: args.eval_per_class] for c in range(len(names))])
    test = HFImages(food["validation"].select(pick.tolist()), transforms(norm.mean, norm.std, False))
    dl = dict(batch_size=128, num_workers=args.workers, pin_memory=True)
    test_loader = torch.utils.data.DataLoader(test, **dl)
    unseen_loader = torch.utils.data.DataLoader(unseen, **dl)

    def score(state):
        visual.load_state_dict(state)
        return accuracy(visual, head, test_loader, device), accuracy(visual, unseen_head, unseen_loader, device)

    original = copy.deepcopy({k: v.detach().clone() for k, v in visual.state_dict().items()})
    base = score(original)
    print(f"Original {args.model}: Food-101 {base[0]:.1%}, {len(unseen_names)} unseen foods {base[1]:.1%}")
    if args.eval_only:
        return

    train = HFImages(food["train"], transforms(norm.mean, norm.std, True))
    loader = torch.utils.data.DataLoader(train, batch_size=args.batch, shuffle=True, drop_last=True,
                                         num_workers=args.workers, pin_memory=True)
    steps = int(len(loader) * args.epochs)
    warmup = min(500, steps // 10)
    params = [p for p in visual.parameters() if p.requires_grad]
    decay = [p for p in params if p.ndim > 1]
    no_decay = [p for p in params if p.ndim <= 1]
    opt = torch.optim.AdamW([{"params": decay, "weight_decay": 0.1}, {"params": no_decay, "weight_decay": 0}], lr=args.lr)
    sched = torch.optim.lr_scheduler.LambdaLR(
        opt, lambda s: (s + 1) / warmup if s < warmup else 0.5 * (1 + math.cos(math.pi * (s - warmup) / max(1, steps - warmup))))

    visual.train()
    step, start = 0, time.time()
    while step < steps:
        for x, y in loader:
            x, y = x.to(device, non_blocking=True), y.to(device, non_blocking=True)
            with torch.autocast("cuda", dtype=torch.bfloat16):
                e = visual(x)
            logits = scale * F.normalize(e.float(), dim=-1) @ head.T
            loss = F.cross_entropy(logits, y, label_smoothing=0.1)
            opt.zero_grad(set_to_none=True)
            loss.backward()
            torch.nn.utils.clip_grad_norm_(params, 1.0)
            opt.step()
            sched.step()
            step += 1
            if step % 100 == 0 or step == steps:
                rate = step / (time.time() - start)
                print(f"step {step}/{steps}  loss {loss.item():.3f}  {rate:.1f} it/s  ~{(steps - step) / rate / 60:.0f} min left", flush=True)
            if step >= steps:
                break

    tuned = {k: v.detach().clone() for k, v in visual.state_dict().items()}
    results = {0.0: base, 1.0: score(tuned)}
    for a in [float(s) for s in args.alphas.split(",")]:
        results[a] = score(mix(original, tuned, a))
    print("\nalpha  Food-101  unseen foods")
    for a in sorted(results):
        print(f"{a:.1f}    {results[a][0]:.1%}     {results[a][1]:.1%}")
    # Keep the best mean, but never an alpha that knows the unseen foods worse than the original.
    ok = [a for a in results if 0 < a < 1 and results[a][1] >= base[1] - 0.005] or [min(a for a in results if a > 0)]
    best = max(ok, key=lambda a: sum(results[a]))
    os.makedirs(os.path.dirname(args.out), exist_ok=True)
    torch.save({k: v.cpu() for k, v in mix(original, tuned, best).items()}, args.out)
    print(f"\nSaved alpha {best} to {args.out}: Food-101 {base[0]:.1%} -> {results[best][0]:.1%}, "
          f"unseen {base[1]:.1%} -> {results[best][1]:.1%}")


if __name__ == "__main__":
    main()
    sys.stdout.flush()
    # The ROCm runtime on Windows can hang while shutting down; everything is saved by now.
    os._exit(0)

# FEAST food photo model

FEAST recognises food in a photo on the phone with a CLIP model: the photo becomes an image vector, every
food name is stored as a text vector, and the closest names are the guesses. A food is known as soon as its
name is in a list, so the model covers far more than the foods it was trained on.

| Piece | What it is |
|---|---|
| Image encoder | Apple's MobileCLIP2-S2 (`open_clip`, `dfndr2b` weights), 36 M parameters, 256 × 256 input, converted to Core ML (float16, pixel scaling inside). About 70 MB. |
| Names | `vocab/` lists, about 8,900 foods, 1,600 with Hebrew. Each name is turned into a vector with the text encoder, averaged over five sentence templates ("a photo of {}, a type of food." …), float16. About 9 MB. |
| Output | `Sources/App/FoodModel/FoodCLIP.mlpackage`, `food-vocab.json`, `food-vocab.bin`. The app finds them on its own (`FoodModel` in `Sources/App/QuickLogViews.swift`, `FoodVocab` in `Sources/FeastKit`). |

## Name lists (`vocab/`)

One food per line, `English<TAB>Hebrew` (Hebrew optional). Duplicates are merged and the first Hebrew wins, in this order:

1. The built-in foods in `Sources/FeastKit/BuiltinFoods.swift`.
2. `extra.tsv`: everyday, Israeli and training foods. **Add a line here to teach the model a food**, then run `build.py --skip-coreml`.
3. `food101.txt`: the 101 Food-101 dishes.
4. `wikidata-dishes.tsv`: dishes, fruit, vegetables, breads, cheeses, cakes and drinks from Wikidata (CC0) that have a page on 8 or more Wikipedias.
5. `off-categories.tsv`: Open Food Facts categories (ODbL), without non-food branches, wine and beer appellations, and names about labels or diets ("organic", "low fat", "for babies").

Lists 4 and 5 are downloaded by `build.py --refresh-lists` and committed, so builds repeat.

## Building

Python 3.11. Two environments, because the Core ML converter needs a plain CPU PyTorch it supports, and the
GPU one may be a preview build:

```powershell
# Build environment (CPU): names, vectors, Core ML.
py -3.11 -m venv ml\.venv-build
ml\.venv-build\Scripts\python -m pip install torch==2.7.0 torchvision==0.22.0 --index-url https://download.pytorch.org/whl/cpu
ml\.venv-build\Scripts\python -m pip install -r ml\requirements.txt
```

On Windows, coremltools has no wheel with its native parts. Its converter is plain Python, so unzip the Linux
wheel into the environment; `coreml_shim.py` stands in for the two native modules (writing `weight.bin` and
the `.mlpackage` manifest). The tests on CI check the result against PyTorch.

```powershell
ml\.venv-build\Scripts\python -m pip download coremltools==9.0 --no-deps --only-binary=:all: --platform manylinux2014_x86_64 --python-version 3.11 -d $env:TEMP\ct
Copy-Item $env:TEMP\ct\coremltools-9.0-*.whl $env:TEMP\ct.zip; Expand-Archive $env:TEMP\ct.zip ml\.venv-build\Lib\site-packages -Force
```

Then:

```powershell
ml\.venv-build\Scripts\python ml\build.py                    # everything, about 15 minutes on a CPU
ml\.venv-build\Scripts\python ml\build.py --skip-coreml      # only the names, after editing a list
ml\.venv-build\Scripts\python ml\build.py --refresh-lists    # download lists 4 and 5 again
```

`build.py` also writes `Tests/FEASTTests/Resources/food-check.png` and `.json`: a drawn picture and its
PyTorch embedding. `FoodModelFilesTests` runs the Core ML model on the simulator and needs the same vector.

## Fine-tuning (optional, GPU)

`finetune.py` trains the image encoder on Food-101 against the fixed text vectors of the 101 names, then
averages every weight with the original (WiSE-FT, Wortsman et al. 2022). The average keeps most of the gain
on the trained foods without forgetting the rest; it is checked on Food-101 and on the 98 foods of Food
Vision 199 whose names aren't Food-101's (178 foods), and the best averaging weight that doesn't lose on those is saved.

Last run (11 December 2026, AMD RX 9060 XT, 2 epochs, about 2.5 hours), top-1 accuracy:

| Image encoder | Food-101 (50 test photos per dish) | 178 other foods |
|---|---|---|
| MobileCLIP-S2, original | 89.7 % | 70.8 % |
| MobileCLIP2-S2, original | 91.1 % | 71.2 % |
| MobileCLIP2-S2, fine-tuned | 91.8 % | 66.1 % |
| MobileCLIP2-S2, averaged 0.3 (shipped) | 92.3 % | 71.1 % |
| averaged 0.5 / 0.7 | 92.6 % / 92.6 % | 70.3 % / 69.2 % |

These are choices among one set of names at a time; in the app all 8,900 names compete, so the first guess
is right less often, which is why FEAST shows up to five.

```powershell
# GPU environment. AMD Radeon RX 9000 (ROCm preview wheels for Windows):
py -3.11 -m venv ml\.venv
ml\.venv\Scripts\python -m pip install --index-url https://rocm.nightlies.amd.com/v2/gfx120X-all/ torch torchvision
# or NVIDIA: pip install torch torchvision --index-url https://download.pytorch.org/whl/cu128
ml\.venv\Scripts\python -m pip install open_clip_torch timm datasets huggingface_hub tqdm

# Food Vision 199 test images, for the unseen-foods check:
ml\.venv\Scripts\python -c "from huggingface_hub import snapshot_download as s; s('mrdbourke/food_vision_199_classes', repo_type='dataset', allow_patterns=['test/*'], local_dir='../ml-cache/fv199')"

ml\.venv\Scripts\python ml\finetune.py
ml\.venv-build\Scripts\python ml\build.py --weights ml\out\feast-visual.pt
```

Set `HF_HOME` to keep the datasets (about 5 GB) outside the repo. `ml/out/` and the environments are not committed.

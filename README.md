# osl-worker-comfyui

`runpod/worker-comfyui:5.10.0-base` plus two small changes:

1. **`extra_model_paths.yaml`** maps the modern ComfyUI model folders (`diffusion_models`, `text_encoders`,
   `latent_upscale_models`, `model_patches`), which the stock image lacks. It searches the worker's local copy
   (`/models-local`) first and the RunPod volume (`/runpod-volume/models/...`) second.
2. **`osl-start.sh`** (the image CMD) copies the endpoint's model files from the RunPod global volume to the local
   container disk with parallel byte-range reads, then runs the stock `/start.sh`. The global volume is
   object-backed: ComfyUI's scattered reads ran at ~2 MB/s there, while parallel ranged reads ran at ~230 MB/s
   (benchmark, 2 Dec 2026). Files are chosen per endpoint with `OSL_SYNC` (before ComfyUI starts) and
   `OSL_BACKGROUND` (after); see the script header. The endpoint's container disk must fit the copied files.

| Tag | Contents |
| :-- | :-- |
| `5.10.0-osl1` | base + model folder mappings |
| `5.10.0-osl2` | osl1 + local copy at startup (`osl-start.sh`) |
| `5.10.0-osl3` | osl2 + per-chunk retries with backoff, failed chunks re-run with fewer readers |

Built by `.github/workflows/build.yml` with `crane append` / `crane mutate` (registry to registry, no Docker
needed). `Dockerfile` is the equivalent reference build.

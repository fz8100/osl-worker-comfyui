# osl-worker-comfyui

`runpod/worker-comfyui:5.10.0-base` plus an `extra_model_paths.yaml` that also maps the modern ComfyUI model folders
(`diffusion_models`, `text_encoders`, `latent_upscale_models`, `model_patches`) on the RunPod volume (`/runpod-volume/models/...`).
The stock image only maps the legacy folders, so loaders such as `LatentUpscaleModelLoader` can't see files on a volume.

Image: `ghcr.io/fz8100/osl-worker-comfyui:5.10.0-osl1` (built by `.github/workflows/build.yml` with `crane append`).

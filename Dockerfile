# Reference build (equivalent to what the GitHub Action produces with crane append).
FROM runpod/worker-comfyui:5.10.0-base
COPY extra_model_paths.yaml /comfyui/extra_model_paths.yaml

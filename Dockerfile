# Reference build (equivalent to what the GitHub Action produces with crane append + mutate).
FROM runpod/worker-comfyui:5.10.0-base
COPY extra_model_paths.yaml /comfyui/extra_model_paths.yaml
COPY --chmod=755 osl-start.sh /osl-start.sh
CMD ["/osl-start.sh"]

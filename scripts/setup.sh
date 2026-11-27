# Called by hub setup
# Installs NVIDIA drivers, Docker, NVIDIA Container Toolkit, huggingface CLI.
# Idempotent — safe to run multiple times.

echo "=== Inference Hub Setup ==="
echo ""

need_sudo=false

# --- NVIDIA Drivers ---
echo "[1/5] Checking NVIDIA drivers..."
if command -v nvidia-smi &>/dev/null && nvidia-smi &>/dev/null; then
    echo "  OK: $(nvidia-smi --query-gpu=driver_version --format=csv,noheader | head -1)"
else
    echo "  Installing NVIDIA driver 570 (required for modern vLLM images)..."
    need_sudo=true
    sudo apt-get update
    sudo apt-get install -y nvidia-driver-570
    echo "  Installed. A REBOOT is required before continuing."
    echo "  After reboot, re-run: ./hub setup"
    exit 0
fi

# --- Docker ---
echo "[2/5] Checking Docker..."
if command -v docker &>/dev/null; then
    echo "  OK: $(docker --version)"
else
    echo "  Installing Docker..."
    need_sudo=true
    sudo apt-get update
    sudo apt-get install -y ca-certificates curl
    sudo install -m 0755 -d /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg | sudo gpg --dearmor --yes -o /etc/apt/keyrings/docker.gpg
    sudo chmod a+r /etc/apt/keyrings/docker.gpg
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
        sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
    sudo apt-get update
    sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
    sudo usermod -aG docker "$USER"
    echo "  Installed. You may need to log out and back in for group membership."
fi

# --- NVIDIA Container Toolkit ---
echo "[3/5] Checking NVIDIA Container Toolkit..."
if command -v nvidia-ctk &>/dev/null; then
    echo "  OK: $(nvidia-ctk --version 2>/dev/null || echo 'installed')"
else
    echo "  Installing NVIDIA Container Toolkit..."
    need_sudo=true
    curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey | \
        sudo gpg --dearmor --yes -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
    curl -s -L https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list | \
        sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' | \
        sudo tee /etc/apt/sources.list.d/nvidia-container-toolkit.list
    sudo apt-get update
    sudo apt-get install -y nvidia-container-toolkit
fi

# --- Configure Docker runtime ---
echo "[4/5] Configuring Docker NVIDIA runtime..."
if docker info 2>/dev/null | grep -q "nvidia"; then
    echo "  OK: NVIDIA runtime configured"
else
    need_sudo=true
    sudo nvidia-ctk runtime configure --runtime=docker
    sudo systemctl restart docker
    echo "  Configured and Docker restarted"
fi

# --- huggingface CLI (hf) ---
echo "[5/5] Checking huggingface CLI..."
if command -v hf &>/dev/null; then
    echo "  OK: $(hf version 2>/dev/null || echo 'installed')"
elif command -v huggingface-cli &>/dev/null; then
    echo "  OK: $(huggingface-cli version 2>/dev/null || echo 'installed (legacy command)')"
else
    echo "  Installing huggingface CLI..."
    if command -v pipx &>/dev/null; then
        pipx install huggingface_hub[cli]
    else
        sudo apt-get install -y pipx
        pipx install huggingface_hub[cli]
    fi
    echo "  Installed"
fi

# --- .env ---
echo ""
if [[ ! -f "$HUB_DIR/.env" ]]; then
    cp "$HUB_DIR/.env.example" "$HUB_DIR/.env"
    echo "Created .env from .env.example"
fi

# --- GPU auto-detection ---
ENV_FILE="$HUB_DIR/.env"

update_env() {
    local key="$1" value="$2"
    if grep -q "^${key}=" "$ENV_FILE"; then
        sed -i "s|^${key}=.*|${key}=${value}|" "$ENV_FILE"
    else
        echo "${key}=${value}" >> "$ENV_FILE"
    fi
}

if command -v nvidia-smi &>/dev/null && nvidia-smi &>/dev/null; then
    echo "=== Detecting GPU hardware ==="

    GPU_COUNT=$(nvidia-smi --query-gpu=count --format=csv,noheader | head -1 | xargs)
    GPU_NAME=$(nvidia-smi --query-gpu=name --format=csv,noheader | head -1 | xargs)
    GPU_VRAM_MB=$(nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits | head -1 | xargs)
    TOTAL_VRAM_MB=0
    while IFS= read -r line; do
        TOTAL_VRAM_MB=$((TOTAL_VRAM_MB + $(echo "$line" | xargs)))
    done < <(nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits)
    TOTAL_VRAM_GB=$((TOTAL_VRAM_MB / 1024))

    # Detect CUDA version supported by driver
    CUDA_VERSION=$(nvidia-smi | grep -oP 'CUDA Version: \K[0-9]+\.[0-9]+' || echo "unknown")

    echo "  GPUs:       $GPU_COUNT x $GPU_NAME"
    echo "  VRAM/GPU:   $((GPU_VRAM_MB / 1024)) GB"
    echo "  Total VRAM: ${TOTAL_VRAM_GB} GB"
    echo "  CUDA:       $CUDA_VERSION"
    echo ""

    # Set vLLM image tag based on CUDA version
    CUDA_MAJOR=$(echo "$CUDA_VERSION" | cut -d. -f1)
    CUDA_MINOR=$(echo "$CUDA_VERSION" | cut -d. -f2)
    if [[ "$CUDA_MAJOR" -ge 13 ]]; then
        # CUDA 13+ (driver 580+) is too new for current vLLM images.
        # Best option: downgrade to driver 570 (CUDA 12.8) for full compatibility.
        update_env "VLLM_IMAGE_TAG" "v0.10.2"
        echo "  vLLM image: v0.10.2 (CUDA $CUDA_VERSION)"
        echo "  WARNING: CUDA 13+ may cause issues with vLLM on consumer GPUs."
        echo "  Recommended: install nvidia-driver-570 (CUDA 12.8) instead:"
        echo "    sudo apt-get install nvidia-driver-570 && sudo reboot"
    elif [[ "$CUDA_MAJOR" -eq 12 ]] && [[ "$CUDA_MINOR" -ge 8 ]]; then
        update_env "VLLM_IMAGE_TAG" "v0.10.2"
        echo "  vLLM image: v0.10.2 (CUDA $CUDA_VERSION)"
    elif [[ "$CUDA_MAJOR" -eq 12 ]] && [[ "$CUDA_MINOR" -ge 4 ]]; then
        update_env "VLLM_IMAGE_TAG" "v0.8.4"
        echo "  vLLM image: v0.8.4 (pinned for CUDA $CUDA_VERSION)"
        echo "  Note: install nvidia-driver-570 for the latest vLLM features"
    else
        update_env "VLLM_IMAGE_TAG" "v0.6.6"
        echo "  vLLM image: v0.6.6 (pinned for CUDA $CUDA_VERSION)"
        echo "  Warning: very old CUDA version, consider updating NVIDIA driver"
    fi
    echo ""

    # Configure GPU indices
    if [[ "$GPU_COUNT" -eq 1 ]]; then
        update_env "SMALL_MODEL_GPU" "0"
        update_env "LARGE_MODEL_GPUS" "0"
        update_env "TENSOR_PARALLEL_SIZE" "1"
    elif [[ "$GPU_COUNT" -eq 2 ]]; then
        update_env "SMALL_MODEL_GPU" "0"
        update_env "LARGE_MODEL_GPUS" "0,1"
        update_env "TENSOR_PARALLEL_SIZE" "2"
    elif [[ "$GPU_COUNT" -ge 3 ]]; then
        update_env "SMALL_MODEL_GPU" "0"
        # Use all GPUs for the large model
        GPUS=$(seq -s, 0 $((GPU_COUNT - 1)))
        update_env "LARGE_MODEL_GPUS" "$GPUS"
        update_env "TENSOR_PARALLEL_SIZE" "$GPU_COUNT"
    fi

    update_env "MAX_MODEL_LEN" "32768"
    update_env "TOOL_CALL_PARSER" "gemma4"
    update_env "LITELLM_PORT" "4200"

    # Choose models based on total VRAM. Defaults are Google Gemma 4:
    #   large slot = 26B-A4B MoE (text + image, 4B active) — the main model, served as "gemma-4-26b-a4b" and "default"
    #   small slot = 12B (text + image + audio + video) on 160GB+ (own share of GPU 0), else E4B (text + image + audio)
    # SMALL_GPU_MEM_UTIL for the 12B: 0.46 on a 96GB card = ~41.7GB (24GB weights + KV for 2x 131072-token
    # requests), measured 2026-11-27. The 12B needs vLLM >= 0.34 (the April 2026 nightly can't load gemma4_unified).
    if [[ "$TOTAL_VRAM_GB" -ge 160 ]]; then
        # 160GB+ (e.g. 2x RTX Pro 6000): both models, generous memory
        update_env "SMALL_MODEL" "google/gemma-4-12B-it"
        update_env "LARGE_MODEL" "google/gemma-4-26B-A4B-it"
        update_env "SMALL_GPU_MEM_UTIL" "0.46"
        update_env "LARGE_GPU_MEM_UTIL" "0.65"
        echo "  Config: gemma-4-26b-a4b (main, default) + gemma-4-12b"
    elif [[ "$TOTAL_VRAM_GB" -ge 80 ]]; then
        # 80-159GB (e.g. single 96GB, or 2x48GB): small + large fits tight
        # Usually one card shared by both models, so the second model stays the lighter E4B.
        update_env "SMALL_MODEL" "google/gemma-4-E4B-it"
        update_env "LARGE_MODEL" "google/gemma-4-26B-A4B-it"
        update_env "SMALL_GPU_MEM_UTIL" "0.20"
        update_env "LARGE_GPU_MEM_UTIL" "0.55"
        echo "  Config: gemma-4-26b-a4b (main, default) + gemma-4-e4b, conservative memory"
    elif [[ "$TOTAL_VRAM_GB" -ge 30 ]]; then
        # 30-79GB (e.g. RTX 5090 32GB, or 2x24GB): small model only
        update_env "SMALL_MODEL" "google/gemma-4-E4B-it"
        update_env "LARGE_MODEL" ""
        update_env "SMALL_GPU_MEM_UTIL" "0.60"
        echo "  Config: gemma-4-e4b only (also \"default\") — not enough VRAM for a second model"
    else
        # <30GB (e.g. RTX 4090 24GB): small model only, tight memory
        update_env "SMALL_MODEL" "google/gemma-4-E4B-it"
        update_env "LARGE_MODEL" ""
        update_env "SMALL_GPU_MEM_UTIL" "0.80"
        echo "  Config: gemma-4-e4b only (also \"default\") — not enough VRAM for a second model"
    fi

    echo "  GPU settings written to .env"
fi

# --- API keys and database ---
echo ""
echo "=== API Key Setup ==="
echo ""

# Generate master key if not already set
CURRENT_MASTER=$(grep "^LITELLM_MASTER_KEY=" "$ENV_FILE" 2>/dev/null | cut -d= -f2- | sed 's/#.*//' | xargs || true)
if [[ -z "$CURRENT_MASTER" ]]; then
    MASTER_KEY="sk-master-$(openssl rand -hex 16)"
    update_env "LITELLM_MASTER_KEY" "$MASTER_KEY"
    echo "Generated master key: $MASTER_KEY"
else
    MASTER_KEY="$CURRENT_MASTER"
    echo "Master key already set (keeping existing)"
fi

# Generate Postgres password if not already set
CURRENT_PG_PASS=$(grep "^POSTGRES_PASSWORD=" "$ENV_FILE" 2>/dev/null | cut -d= -f2- | sed 's/#.*//' | xargs || true)
if [[ -z "$CURRENT_PG_PASS" ]]; then
    PG_PASS="$(openssl rand -hex 16)"
    update_env "POSTGRES_PASSWORD" "$PG_PASS"
    echo "Generated database password"
else
    echo "Database password already set (keeping existing)"
fi

echo ""
echo "  Master key (admin only): $MASTER_KEY"

echo ""
echo "=== Setup complete ==="
echo ""
echo "Next steps:"
echo "  1. Edit .env — set HF_TOKEN (get from https://huggingface.co/settings/tokens)"
echo "  2. Run: ./hub pull-models"
echo "  3. Run: ./hub start"
echo "  4. Run: ./hub add-key <username>    # create API keys for your team"

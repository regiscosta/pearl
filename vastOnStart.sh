#!/bin/bash
# ==============================================================================
# Script de Inicialização Automatizado para Vast.ai (Mineração Kryptex: PRL + XEL)
# Repositório: https://github.com/regiscosta/pearl
# Minerador: SRBMiner-Multi 3.7.5 (Kryptex Release Oficial)
# - GPU: Pearl (PRL via pearlhash) na pool prl.kryptex.network:7048
# - CPU: Xelis (XEL via xelishashv3) na pool xel.kryptex.network:7019
# ==============================================================================

# Carrega variáveis injetadas pela Vast.ai se presentes no ambiente do sistema
if [ -f /etc/environment ]; then
    set -a
    . /etc/environment 2>/dev/null || true
    set +a
fi

# Configurações do Usuário Kryptex e Pools
KRYPTEX_USER="${KRYPTEX_USER:-${WALLET:-krxY4RQDGJ}}"
PRL_POOL="${PRL_POOL:-prl.kryptex.network:7048}"
XEL_POOL="${XEL_POOL:-xel.kryptex.network:7019}"
CPU_THREAD_PERCENT="${CPU_THREAD_PERCENT:-75}"
CPU_MINING_ENABLED="${CPU_MINING_ENABLED:-true}"
API_URL="${API_URL:-https://disciplinary-temperatures-mild-conventions.trycloudflare.com}"

# Tenta sincronizar a URL pública mais recente publicada no repositório GitHub (anti-cache)
LATEST_TUNNEL_URL=$(curl -sSL -m 5 "https://raw.githubusercontent.com/regiscosta/pearl/main/tunnel_url.txt?_=$(date +%s)" 2>/dev/null | tr -d '\r\n ' | head -n 1)
if [[ "$LATEST_TUNNEL_URL" =~ ^https://.*\.trycloudflare\.com ]]; then
    API_URL="$LATEST_TUNNEL_URL"
fi

# Determina o INSTANCE_ID da máquina da Vast.ai
INSTANCE_ID="${INSTANCE_ID:-${VAST_CONTAINERLABEL:-}}"
if [ -z "$INSTANCE_ID" ] && [ -f ~/.vast_containerlabel ]; then
    INSTANCE_ID="$(cat ~/.vast_containerlabel 2>/dev/null || echo "")"
elif [ -z "$INSTANCE_ID" ] && [ -f /root/.vast_containerlabel ]; then
    INSTANCE_ID="$(cat /root/.vast_containerlabel 2>/dev/null || echo "")"
fi
# Se ainda vazio, extrai dígitos do hostname (ex: c.52464923 ou vast-52464923)
if [ -z "$INSTANCE_ID" ]; then
    RAW_H=$(cat /etc/hostname 2>/dev/null || hostname 2>/dev/null || echo "")
    NUM_H=$(echo "$RAW_H" | tr -cd '0-9')
    if [ ${#NUM_H} -ge 5 ]; then
        INSTANCE_ID="$NUM_H"
    fi
fi

# Determina o nome do worker preferencialmente pelo VAST_CONTAINERLABEL ou INSTANCE_ID
if [ -n "$VAST_CONTAINERLABEL" ]; then
    WORKER="$VAST_CONTAINERLABEL"
elif [ -n "$INSTANCE_ID" ]; then
    WORKER="$INSTANCE_ID"
elif [ -f ~/.vast_containerlabel ]; then
    WORKER="$(cat ~/.vast_containerlabel)"
elif [ -f /root/.vast_containerlabel ]; then
    WORKER="$(cat /root/.vast_containerlabel)"
else
    WORKER="$(hostname)"
fi

# Sanitiza o nome do worker:
# Substitui '.' por '_' para evitar que o Stratum da Kryptex interprete o '.' como novo delimitador
# e acabe truncando o nome do worker (ex: hostname 'c.52464923' era truncado para apenas 'c')
WORKER=$(echo "$WORKER" | tr '.' '_' | tr -cd 'a-zA-Z0-9_-')

# Se o worker ficou vazio, ou se for apenas 'c' ou 'C', recupera o hostname completo ou id da máquina
if [ -z "$WORKER" ] || [ "$WORKER" = "c" ] || [ "$WORKER" = "C" ]; then
    RAW_HOST=$(cat /etc/hostname 2>/dev/null || hostname 2>/dev/null || echo "")
    CLEAN_HOST=$(echo "$RAW_HOST" | tr '.' '_' | tr -cd 'a-zA-Z0-9_-')
    if [ -n "$CLEAN_HOST" ] && [ "$CLEAN_HOST" != "c" ] && [ "$CLEAN_HOST" != "C" ]; then
        WORKER="$CLEAN_HOST"
    else
        CONTAINER_SHORT=$(cat /etc/machine-id 2>/dev/null | cut -c1-8)
        if [ -n "$CONTAINER_SHORT" ]; then
            WORKER="c_${CONTAINER_SHORT}"
        else
            WORKER="vast_$(date +%s | cut -c6-10)"
        fi
    fi
fi

# Formata wallet como USER.WORKER
if [[ "$KRYPTEX_USER" != *"."* && "$KRYPTEX_USER" != *"/"* ]]; then
    MINER_WALLET="${KRYPTEX_USER}.${WORKER}"
else
    MINER_WALLET="${KRYPTEX_USER}"
fi

echo "=== INICIANDO CONFIGURAÇÃO KRYPTEX (PRL + XEL) ==="
echo "Data/Hora: $(date)"
echo "Usuário Kryptex: $KRYPTEX_USER"
echo "Worker: $WORKER"
echo "Pool PRL (GPU): $PRL_POOL"
echo "Pool XEL (CPU): $XEL_POOL"
echo "================================================="

# 0. Correção de segurança do OpenSSH (evita "Authentication refused: bad ownership or modes for directory /root")
chmod 700 /root 2>/dev/null || true
chmod 700 /root/.ssh 2>/dev/null || true
chmod 600 /root/.ssh/authorized_keys 2>/dev/null || true

# 1. Garantir ferramentas básicas (somente se ausentes)
echo "[1/4] Verificando dependências básicas..."
if ! command -v curl &>/dev/null || ! command -v tar &>/dev/null; then
    echo "  Instalando pacotes essenciais ausentes..."
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq && apt-get install -y --no-install-recommends curl tar gzip wget > /dev/null 2>&1
    rm -rf /var/lib/apt/lists/* /var/cache/apt/* 2>/dev/null || true
else
    echo "  Ferramentas essenciais disponíveis (curl, tar) ✓"
fi

# 2. Localização e Extração otimizada do SRBMiner-Multi v3.7.5 (Kryptex Oficial)
echo "[2/4] Verificando SRBMiner-Multi v3.7.5..."
SRBMINER_URL="https://github.com/kryptex-miners-org/kryptex-miners/releases/download/srbminer-3-7-5/SRBMiner-Multi-3-7-5-Linux.tar.gz"

SRBMINER_BIN=""
if [ -f "/usr/local/bin/SRBMiner-MULTI" ]; then
    SRBMINER_BIN="/usr/local/bin/SRBMiner-MULTI"
    echo "  Binário pré-instalado na imagem Docker encontrado em /usr/local/bin/SRBMiner-MULTI ✓"
elif [ -f "./SRBMiner-MULTI" ]; then
    SRBMINER_BIN="./SRBMiner-MULTI"
    echo "  Binário local encontrado em ./SRBMiner-MULTI ✓"
else
    echo "  Binário ausente, baixando via stream..."
    # Baixa via stream direto para o tar (economiza 50MB de tarball no disco e é 2x mais rápido)
    if command -v curl &>/dev/null; then
        curl -sSL "$SRBMINER_URL" | tar -xz --wildcards "*SRBMiner-MULTI" 2>/dev/null
    else
        wget -qO- "$SRBMINER_URL" | tar -xz --wildcards "*SRBMiner-MULTI" 2>/dev/null
    fi

    FOUND_BIN=$(find . -maxdepth 2 -type f -name "SRBMiner-MULTI" | head -n 1)
    if [ -n "$FOUND_BIN" ]; then
        mv "$FOUND_BIN" ./SRBMiner-MULTI
        EXT_DIR=$(dirname "$FOUND_BIN")
        if [ "$EXT_DIR" != "." ] && [ "$EXT_DIR" != "./" ]; then
            rm -rf "$EXT_DIR" 2>/dev/null || true
        fi
        SRBMINER_BIN="./SRBMiner-MULTI"
    fi
fi

if [ -z "$SRBMINER_BIN" ] || [ ! -f "$SRBMINER_BIN" ]; then
    echo "ERRO CRÍTICO: Binário SRBMiner-MULTI não encontrado!"
    exit 1
fi

chmod +x "$SRBMINER_BIN"

# Limpeza de arquivos residuais e caches
rm -f srbminer.tar.gz workload.tar.gz 2>/dev/null || true
rm -rf /tmp/* /var/tmp/* 2>/dev/null || true

# 3. Iniciar Mineração GPU (Pearl / PRL via Kryptex)
echo "[3/4] Iniciando Mineração GPU (PRL via Kryptex)..."
nohup "$SRBMINER_BIN" \
    --disable-cpu \
    --algorithm pearlhash \
    --pool "$PRL_POOL" \
    --wallet "$MINER_WALLET" \
    --log-file miner.log \
    --log-file-mode 0 \
    --extended-log \
    > /dev/null 2>&1 &

echo "  Minerador GPU (PRL) iniciado com PID: $!"

# 4. Iniciar Mineração CPU (Xelis / XEL via Kryptex) se habilitado
if [ "$CPU_MINING_ENABLED" = "true" ] || [ "$CPU_MINING_ENABLED" = "1" ]; then
    CPU_CORES=$(nproc 2>/dev/null || echo 4)
    CPU_THREADS=$((CPU_CORES * CPU_THREAD_PERCENT / 100))
    if [ "$CPU_THREADS" -lt 1 ]; then
        CPU_THREADS=1
    fi

    echo "[4/4] Iniciando Mineração CPU (XEL via Kryptex, $CPU_THREADS threads)..."
    nohup "$SRBMINER_BIN" \
        --disable-gpu \
        --algorithm xelishashv3 \
        --pool "$XEL_POOL" \
        --wallet "$MINER_WALLET" \
        --cpu-threads "$CPU_THREADS" \
        --log-file cpu_miner.log \
        --log-file-mode 0 \
        --extended-log \
        > /dev/null 2>&1 &

    echo "  Minerador CPU (XEL) iniciado com PID: $!"
fi

echo "=== INICIALIZAÇÃO KRYPTEX CONCLUÍDA COM SUCESSO ==="

# ==============================================================================
# FASE 2B: Health Checks — Verificação de Saúde Pós-Inicialização
# Garante que os mineradores GPU/CPU estão rodando corretamente e notifica o backend
# ==============================================================================
echo ""
echo "=== RODANDO HEALTH CHECKS PRÉ-PUSH ==="

GPUPID=""
CPUPID=""
GPU_STATUS="stopped"
CPU_STATUS="stopped"
BOOT_ERROR=""

# Espera 5 segundos para o minerador GPU iniciar e registrar no log
sleep 5

# --- Verifica Processo GPU (CRÍTICO) ---
if pgrep -f "SRBMiner-MULTI.*pearlhash" > /dev/null 2>&1; then
    GPUPID=$(pgrep -f "SRBMiner-MULTI.*pearlhash" | head -n 1)
    GPU_STATUS="running"
    echo "  [OK] Processo GPU rodando (PID: $GPUPID)"
else
    # Tenta reiniciar o processo de GPU uma vez
    echo "  [WARN] Processo GPU não encontrado. Tentando reiniciar..."
    nohup "$SRBMINER_BIN" \
        --disable-cpu \
        --algorithm pearlhash \
        --pool "$PRL_POOL" \
        --wallet "$MINER_WALLET" \
        --log-file miner.log \
        --log-file-mode 0 \
        --extended-log \
        > /dev/null 2>&1 &
    GPU_PID_RESTART=$!
    sleep 3
    if pgrep -f "SRBMiner-MULTI.*pearlhash" > /dev/null 2>&1; then
        GPUPID=$GPU_PID_RESTART
        GPU_STATUS="restarted"
        echo "  [OK] Processo GPU reiniciado com sucesso (PID: $GPUPID)"
    else
        GPU_STATUS="failed"
        BOOT_ERROR="gpu_not_running"
        echo "  [FAIL] Processo GPU falhou ao iniciar!"
    fi
fi

# --- Verifica Processo CPU (INFORMATIVO, mas crítico para renda) ---
if [ "$CPU_MINING_ENABLED" = "true" ] || [ "$CPU_MINING_ENABLED" = "1" ]; then
    sleep 2
    if pgrep -f "SRBMiner-MULTI.*xelishashv3" > /dev/null 2>&1; then
        CPUPID=$(pgrep -f "SRBMiner-MULTI.*xelishashv3" | head -n 1)
        CPU_STATUS="running"
        echo "  [OK] Processo CPU rodando (PID: $CPUPID)"
    else
        # Tenta reiniciar o processo de CPU uma vez
        echo "  [WARN] Processo CPU não encontrado. Tentando reiniciar..."
        nohup "$SRBMINER_BIN" \
            --disable-gpu \
            --algorithm xelishashv3 \
            --pool "$XEL_POOL" \
            --wallet "$MINER_WALLET" \
            --cpu-threads "$CPU_THREADS" \
            --log-file cpu_miner.log \
            --log-file-mode 0 \
            --extended-log \
            > /dev/null 2>&1 &
        CPU_PID_RESTART=$!
        sleep 3
        if pgrep -f "SRBMiner-MULTI.*xelishashv3" > /dev/null 2>&1; then
            CPUPID=$CPU_PID_RESTART
            CPU_STATUS="restarted"
            echo "  [OK] Processo CPU reiniciado com sucesso (PID: $CPUPID)"
        else
            CPU_STATUS="failed"
            if [ -z "$BOOT_ERROR" ]; then
                BOOT_ERROR="cpu_not_running"
            else
                BOOT_ERROR="${BOOT_ERROR},cpu_not_running"
            fi
            echo "  [FAIL] Processo CPU falhou ao iniciar!"
        fi
    fi
fi

# --- Verifica miner.log para erros de GPU (cuInit, device enumeration) ---
GPU_LOG_ERROR=""
if [ -f miner.log ] && [ "$GPU_STATUS" = "running" ]; then
    if grep -qa -E "(cuInit failed|device enumeration failed|cuda not found|cuda_error|no cuda-capable)" miner.log 2>/dev/null; then
        GPU_LOG_ERROR=$(grep -a -i -E "(cuInit failed|device enumeration failed|cuda not found|cuda_error)" miner.log 2>/dev/null | tail -n 1 | tr -d '\r' | cut -c1-80)
        echo "  [WARN] Erro detectado no miner.log: $GPU_LOG_ERROR"
    fi
fi

# --- Determina status final do boot ---
if [ "$BOOT_ERROR" = "" ] && [ "$GPU_STATUS" = "running" ]; then
    if [ -n "$GPU_LOG_ERROR" ]; then
        BOOT_FINAL_STATUS="partial"
    else
        BOOT_FINAL_STATUS="ready"
    fi
else
    BOOT_FINAL_STATUS="failed"
fi

echo "  Boot final: $BOOT_FINAL_STATUS | GPU=$GPU_STATUS($GPUPID) | CPU=$CPU_STATUS($CPUPID)"

# --- Notifica o backend com status de inicialização ---
if [ -n "$API_URL" ]; then
    JSON_READY="{\"instance_id\": \"${INSTANCE_ID:-0}\", \"status\": \"$BOOT_FINAL_STATUS\", \"worker\": \"$WORKER\", \"gpu_pid\": ${GPUPID:-0}, \"cpu_pid\": ${CPUPID:-0}"
    if [ -n "$GPU_LOG_ERROR" ]; then
        JSON_READY="$JSON_READY, \"gpu_log_error\": \"$GPU_LOG_ERROR\""
    fi
    JSON_READY="$JSON_READY}"

    echo "  Enviando status de boot ao backend: $JSON_READY"
    curl -s -m 10 -X POST \
         -H "Content-Type: application/json" \
         -d "$JSON_READY" \
         "$API_URL/api/services/instance-ready" > /dev/null 2>&1
fi

echo "=== HEALTH CHECKS CONCLUÍDOS ==="
echo ""

# --- Push de Hashrate e Manutenção de Espaço em Disco ---
echo "Iniciando script de monitoramento e push de hashrate em background..."
cat << 'EOF' > push_hashrate.sh
#!/bin/bash
API_URL="$1"
WORKER="$2"
FAIL_COUNT=0

echo "Push de hashrate e monitoramento de logs iniciado: API=$API_URL, Worker=$WORKER"

# Detecta GPU e contagem de GPU se nvidia-smi estiver disponível
GPU_COUNT=1
GPU_NAME="unknown"
if command -v nvidia-smi &> /dev/null; then
    GPU_COUNT=$(nvidia-smi -L | wc -l)
    GPU_NAME=$(nvidia-smi --query-gpu=gpu_name --format=csv,noheader | head -n 1 | tr '[:upper:]' '[:lower:]')
fi

# Detecta contagem de CPUs
CPU_CORES=$(nproc 2>/dev/null || echo 0)

while true; do
    sleep 30

    # 1. Rotação e limpeza contínua de logs para economizar espaço em disco (máx 500 linhas)
    for LOG_FILE in miner.log cpu_miner.log push_hashrate.log; do
        if [ -f "$LOG_FILE" ]; then
            TOTAL_LINES=$(wc -l < "$LOG_FILE" 2>/dev/null || echo 0)
            if [ "$TOTAL_LINES" -gt 1000 ]; then
                tail -n 500 "$LOG_FILE" > "${LOG_FILE}.tmp" 2>/dev/null && mv -f "${LOG_FILE}.tmp" "$LOG_FILE" 2>/dev/null
            fi
        fi
    done

    GPU_HASHRATE=""
    CPU_HASHRATE=""
    GPU_ERROR=""
    
    # Extrai hashrate GPU ou detecta falha no miner.log
    if [ -f miner.log ]; then
        GPU_LINE=$(grep -a -i -E "(total|hashrate)" miner.log | grep -a -i -E "(th/s|gh/s|ph/s|mh/s)" | tail -n 1)
        if [ -n "$GPU_LINE" ]; then
            RAW_MATCH=$(echo "$GPU_LINE" | grep -i -o -E '[0-9]+(\.[0-9]+)?[[:space:]]*[ptgmk]?h/s' | head -n 1)
            if [ -n "$RAW_MATCH" ]; then
                RAW_VAL=$(echo "$RAW_MATCH" | grep -o -E '[0-9]+(\.[0-9]+)?')
                if echo "$RAW_MATCH" | grep -qi "th/s"; then
                    GPU_HASHRATE="$RAW_VAL"
                elif echo "$RAW_MATCH" | grep -qi "gh/s"; then
                    GPU_HASHRATE=$(awk -v v="$RAW_VAL" 'BEGIN {printf "%.3f", v/1000.0}' 2>/dev/null || echo "$RAW_VAL")
                elif echo "$RAW_MATCH" | grep -qi "ph/s"; then
                    GPU_HASHRATE=$(awk -v v="$RAW_VAL" 'BEGIN {printf "%.3f", v*1000.0}' 2>/dev/null || echo "$RAW_VAL")
                elif echo "$RAW_MATCH" | grep -qi "mh/s"; then
                    GPU_HASHRATE=$(awk -v v="$RAW_VAL" 'BEGIN {printf "%.6f", v/1000000.0}' 2>/dev/null || echo "$RAW_VAL")
                fi
            fi
        elif grep -a -qi -E "(cuInit failed|device enumeration failed|cuda not found|cuda_error|no cuda-capable|driver/library version mismatch)" miner.log; then
            GPU_ERROR=$(grep -a -i -E "(cuInit failed|device enumeration failed|cuda not found|cuda_error|driver/library version mismatch)" miner.log | head -n 1 | tr -d '"\r\n' | cut -c 1-80)
        fi
    fi

    # Se não há hashrate de GPU e também não houve erro explícito no log, verifica se o processo de GPU está rodando
    if [ -z "$GPU_HASHRATE" ] && [ -z "$GPU_ERROR" ]; then
        if ! pgrep -f "pearlhash" > /dev/null 2>&1; then
            GPU_ERROR="GPU miner process not running"
        fi
    fi

    # Extrai hashrate CPU do cpu_miner.log (SRBMiner formato nativo)
    if [ -f cpu_miner.log ]; then
        CPU_LINE=$(grep -a -i -E "total:" cpu_miner.log | grep -a -i -E "(kh/s|h/s|mh/s)" | tail -n 1)
        if [ -z "$CPU_LINE" ]; then
            CPU_LINE=$(grep -a -i -E "(total|hashrate)" cpu_miner.log | grep -a -i -E "(kh/s|h/s|mh/s)" | tail -n 1)
        fi
        if [ -n "$CPU_LINE" ]; then
            RAW_MATCH_CPU=$(echo "$CPU_LINE" | grep -i -o -E '[0-9]+(\.[0-9]+)?[[:space:]]*[ptgmk]?h/s' | head -n 1)
            if [ -n "$RAW_MATCH_CPU" ]; then
                RAW_CPU=$(echo "$RAW_MATCH_CPU" | grep -o -E '[0-9]+(\.[0-9]+)?')
                if echo "$RAW_MATCH_CPU" | grep -qi "kh/s"; then
                    CPU_HASHRATE="$RAW_CPU"
                elif echo "$RAW_MATCH_CPU" | grep -qi "mh/s"; then
                    CPU_HASHRATE=$(awk -v v="$RAW_CPU" 'BEGIN {printf "%.3f", v*1000.0}' 2>/dev/null || echo "$RAW_CPU")
                elif echo "$RAW_MATCH_CPU" | grep -qi "h/s"; then
                    CPU_HASHRATE=$(awk -v v="$RAW_CPU" 'BEGIN {printf "%.3f", v/1000.0}' 2>/dev/null || echo "$RAW_CPU")
                fi
            fi
        fi
    fi

    # Monta JSON payload
    JSON="{\"worker\": \"$WORKER\", \"gpu_name\": \"$GPU_NAME\", \"gpu_count\": $GPU_COUNT, \"cpu_cores\": $CPU_CORES"
    
    if [ -n "$GPU_HASHRATE" ]; then
        JSON="$JSON, \"hashrate\": $GPU_HASHRATE"
    fi
    
    if [ -n "$CPU_HASHRATE" ]; then
        JSON="$JSON, \"cpu_hashrate_khs\": $CPU_HASHRATE"
    fi

    if [ -n "$GPU_ERROR" ]; then
        JSON="$JSON, \"gpu_error\": \"$GPU_ERROR\""
    fi
    
    JSON="$JSON}"

    # Checa se há override local injetado em /tmp/current_api_url.txt
    if [ -f /tmp/current_api_url.txt ]; then
        LOCAL_OVERRIDE=$(cat /tmp/current_api_url.txt 2>/dev/null | tr -d '\r\n ')
        if [[ "$LOCAL_OVERRIDE" =~ ^https://.*\.trycloudflare\.com ]] && [ "$LOCAL_OVERRIDE" != "$API_URL" ]; then
            API_URL="$LOCAL_OVERRIDE"
        fi
    fi

    # Só envia se tiver pelo menos um hashrate ou erro detectado
    if [ -n "$API_URL" ] && ([ -n "$GPU_HASHRATE" ] || [ -n "$CPU_HASHRATE" ] || [ -n "$GPU_ERROR" ]); then
        echo "Enviando: GPU=${GPU_HASHRATE:-n/a} TH/s, CPU=${CPU_HASHRATE:-n/a} kH/s, GPU_ERR=${GPU_ERROR:-none} para $API_URL"
        HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" -m 10 -X POST -H "Content-Type: application/json" \
             -d "$JSON" \
             "$API_URL/api/services/push-hashrate" 2>/dev/null || echo "000")
        if [ "$HTTP_CODE" = "200" ]; then
            echo "  ✓ Push entregue com sucesso (HTTP 200 OK)"
            FAIL_COUNT=0
        else
            echo "  ✗ ALERTA: Falha ao entregar push (HTTP $HTTP_CODE) para $API_URL"
            FAIL_COUNT=$((FAIL_COUNT + 1))
            # Auto-recuperação dinâmica: se falhou (HTTP 000 de túnel morto ou >= 2 falhas consecutivas), consulta o GitHub
            if [ "$FAIL_COUNT" -ge 2 ] || [ "$HTTP_CODE" = "000" ] || [ "$HTTP_CODE" = "404" ] || [ "$HTTP_CODE" = "502" ] || [ "$HTTP_CODE" = "503" ]; then
                echo "  🔄 Consultando endpoint dinâmico do túnel no GitHub..."
                FETCHED_URL=$(curl -sSL -m 5 "https://raw.githubusercontent.com/regiscosta/pearl/main/tunnel_url.txt?_=$(date +%s)" 2>/dev/null | tr -d '\r\n ' | head -n 1)
                if [[ "$FETCHED_URL" =~ ^https://.*\.trycloudflare\.com ]] && [ "$FETCHED_URL" != "$API_URL" ]; then
                    echo "  ✅ URL do túnel atualizada com sucesso: $API_URL ➔ $FETCHED_URL"
                    API_URL="$FETCHED_URL"
                    echo "$API_URL" > /tmp/current_api_url.txt 2>/dev/null || true
                    FAIL_COUNT=0
                fi
            fi
        fi
    fi
done
EOF
chmod +x push_hashrate.sh
nohup ./push_hashrate.sh "$API_URL" "$WORKER" > push_hashrate.log 2>&1 &

echo "=== VAST.AI BOOT COMPLETO — MINERADORES INICIADOS COM SUCESSO ==="

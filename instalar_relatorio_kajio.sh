#!/usr/bin/env bash
set -Eeuo pipefail

BASE_DIR="${BASE_DIR:-$HOME/low-latency}"
REPO_URL="https://github.com/LowLatencyOrg/ETL-lowlatency.git"
REPO_DIR="$BASE_DIR/ETL-lowlatency"
RELATORIO_DIR="$REPO_DIR/relatorio-kajio"
IMAGEM="lowlatency-relatorio-kajio:local"
REDE="lowlatency-net"

# Credenciais existentes: nenhuma pergunta interativa sobre Slack ou MySQL.
ENV_FILE="${RELATORIO_ENV_FILE:-$BASE_DIR/relatorio-kajio.env}"

falhar() { echo "Erro: $*" >&2; exit 1; }
trap 'echo "Falha na linha $LINENO (código $?)." >&2' ERR

if (( EUID == 0 )); then
    SUDO=()
else
    SUDO=(sudo)
fi

# Instala somente os pacotes necessários, em Debian/Ubuntu.
PACOTES=()
command -v git >/dev/null 2>&1 || PACOTES+=(git)
command -v docker >/dev/null 2>&1 || PACOTES+=(docker.io)
if (( ${#PACOTES[@]} > 0 )); then
    echo "Instalando dependências do sistema..."
    "${SUDO[@]}" apt-get update
    "${SUDO[@]}" apt-get install -y "${PACOTES[@]}"
fi

DOCKER=(docker)
if ! docker info >/dev/null 2>&1; then
    DOCKER=("${SUDO[@]}" docker)
    if ! "${DOCKER[@]}" info >/dev/null 2>&1; then
        "${SUDO[@]}" systemctl enable --now docker
    fi
fi
"${DOCKER[@]}" info >/dev/null || falhar "Docker indisponível."

mkdir -p "$BASE_DIR"
if [[ -d "$REPO_DIR/.git" ]]; then
    echo "Repositório já existe; utilizando a cópia local."
    # Atualização opcional, sem sobrescrever alterações locais.
    if [[ "${ATUALIZAR_REPO:-0}" == 1 ]]; then
        git -C "$REPO_DIR" pull --ff-only
    fi
elif [[ -e "$REPO_DIR" ]]; then
    falhar "$REPO_DIR já existe, mas não é um clone Git."
else
    echo "Clonando o repositório..."
    git clone "$REPO_URL" "$REPO_DIR"
fi

[[ -d "$RELATORIO_DIR" ]] || falhar "Diretório relatorio-kajio não encontrado."
[[ -f "$RELATORIO_DIR/relatorio_servidor_slack.py" ]] || falhar "relatorio_servidor_slack.py não encontrado."
if [[ -f "$RELATORIO_DIR/requirements_relatorio_slack.txt" ]]; then
    REQUIREMENTS="$RELATORIO_DIR/requirements_relatorio_slack.txt"
elif [[ -f "$RELATORIO_DIR/requirements.txt" ]]; then
    REQUIREMENTS="$RELATORIO_DIR/requirements.txt"
else
    falhar "Arquivo de requirements não encontrado em relatorio-kajio."
fi

# Aceita também um .env local já existente, se nenhum caminho foi informado.
if [[ ! -f "$ENV_FILE" && -z "${RELATORIO_ENV_FILE:-}" && -f "$RELATORIO_DIR/.env" ]]; then
    ENV_FILE="$RELATORIO_DIR/.env"
fi
[[ -r "$ENV_FILE" ]] || falhar "Configure previamente o arquivo $ENV_FILE (consulte o exemplo)."

if ! "${DOCKER[@]}" network inspect "$REDE" >/dev/null 2>&1; then
    echo "Criando rede Docker $REDE..."
    "${DOCKER[@]}" network create "$REDE" >/dev/null
fi

# Contexto isolado: não envia .env, .git ou outros arquivos ao build.
CONTEXTO=$(mktemp -d)
trap 'rm -rf -- "$CONTEXTO"' EXIT
cp "$RELATORIO_DIR/relatorio_servidor_slack.py" "$CONTEXTO/"
cp "$REQUIREMENTS" "$CONTEXTO/requirements.txt"

cat > "$CONTEXTO/Dockerfile" <<'DOCKERFILE'
FROM python:3.12-slim
WORKDIR /app
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1 MPLBACKEND=Agg MPLCONFIGDIR=/tmp/matplotlib
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY relatorio_servidor_slack.py .
RUN useradd --create-home --uid 10001 relatorio
USER relatorio
ENTRYPOINT ["python", "relatorio_servidor_slack.py"]
DOCKERFILE

echo "Construindo imagem Docker..."
"${DOCKER[@]}" build -t "$IMAGEM" "$CONTEXTO"

# Sem argumentos, o Python usa o servidor 1. Outros argumentos são repassados.
echo "Executando relatório e enviando PDF ao Slack..."
"${DOCKER[@]}" run --rm \
    --network "$REDE" \
    --env-file "$ENV_FILE" \
    --add-host=host.docker.internal:host-gateway \
    "$IMAGEM" "$@"

echo "Relatório enviado com sucesso. Container removido."

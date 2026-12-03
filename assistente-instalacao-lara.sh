#!/bin/bash
# Instalador da Lara: sobe só o container Python de captura,
# separado do instalador do grupo (pasta, container e projeto com nomes próprios).

PASTA="$HOME/low-latency-lara"
REPO="https://github.com/LowLatencyOrg/ETL-lowlatency.git"
PROJETO="lowlatency-lara"
CONTAINER="lowlatency-python-lara"

echo "=== Instalação da captura (Lara) ==="
read -r -p "URL do Webhook do Slack: " SLACK_WEBHOOK_URL
read -r -p "IP do banco do grupo: " DB_HOST
read -r -p "Porta do banco [3306]: " DB_PORT
DB_PORT="${DB_PORT:-3306}"
read -r -p "Usuário do banco: " DB_USER
read -r -s -p "Senha do banco: " DB_PASSWORD
echo
read -r -p "Nome do banco [lowLatency]: " DB_NAME
DB_NAME="${DB_NAME:-lowLatency}"

echo "Atualizando a lista de pacotes..."
sudo apt update || { echo "Erro ao atualizar os pacotes."; exit 1; }

if command -v docker >/dev/null 2>&1; then
    echo "Docker já está instalado: $(docker --version)"
else
    echo "Instalando o Docker..."
    sudo apt install -y docker.io git || exit 1
    sudo systemctl enable --now docker
fi

if ! sudo docker compose version >/dev/null 2>&1; then
    echo "Instalando o Docker Compose..."
    sudo apt install -y docker-compose-v2 || exit 1
fi

mkdir -p "$PASTA"
cd "$PASTA" || exit 1

if [ -d "ETL-lowlatency" ]; then
    echo "Repositório já baixado, atualizando..."
    git -C ETL-lowlatency pull
else
    echo "Baixando o repositório do script Python..."
    git clone "$REPO" || exit 1
fi

echo "Criando o Dockerfile..."
cat > Dockerfile <<'DOCKERFILE'
FROM python:3.12-slim
WORKDIR /app
COPY ETL-lowlatency/ /app/
RUN pip install --no-cache-dir psutil mysql-connector-python requests \
    && if [ -f requirements.txt ]; then pip install --no-cache-dir -r requirements.txt; fi
CMD ["python", "script-captura.py"]
DOCKERFILE

echo "Criando o docker-compose..."
cat > docker-compose.yaml <<COMPOSE
services:
  captura:
    build: .
    container_name: ${CONTAINER}
    restart: unless-stopped
    environment:
      - SLACK_WEBHOOK_URL
      - DB_HOST
      - DB_PORT
      - DB_USER
      - DB_PASSWORD
      - DB_NAME
      - PYTHONUNBUFFERED=1
COMPOSE

echo "Construindo e iniciando o container..."
if ! sudo env SLACK_WEBHOOK_URL="$SLACK_WEBHOOK_URL" \
    DB_HOST="$DB_HOST" DB_PORT="$DB_PORT" DB_USER="$DB_USER" \
    DB_PASSWORD="$DB_PASSWORD" DB_NAME="$DB_NAME" \
    docker compose -p "$PROJETO" up -d --build; then
    echo "Erro ao iniciar o container."
    exit 1
fi

echo
echo "Captura rodando no container $CONTAINER!"
echo "Ver a captura:   sudo docker logs -f $CONTAINER"
echo "Parar:           cd $PASTA && sudo docker compose -p $PROJETO down"

#!/bin/bash

BASE_DIR="$HOME/low-latency"
read -r -p "Digite a URL do Webhook do Slack: " SLACK_WEBHOOK_URL
echo "Iniciando configuração do ambiente"

echo "Atualizando pacotes..."

if ! sudo apt update || ! sudo apt upgrade -y; then
    echo "Erro ao atualizar os pacotes."
    exit 1
fi

echo "Pacotes atualizados com sucesso!"

if command -v docker >/dev/null 2>&1; then
    echo "Docker já está instalado:"
    docker --version
else
    echo "Instalando o Docker..."
    sudo apt install -y docker.io
    sudo systemctl enable --now docker
    echo "Docker instalado com sucesso!"
fi

if ! sudo docker compose version >/dev/null 2>&1; then
    echo "Instalando Docker Compose..."
    sudo apt install -y docker-compose-v2
fi

if ! sudo docker network inspect lowlatency-net >/dev/null 2>&1; then
    echo "Criando rede Docker..."
    sudo docker network create lowlatency-net
fi

mkdir -p "$BASE_DIR"
cd "$BASE_DIR"

echo "Iniciando isntalação do Java"

echo "Baixando os arquivos do client.JAR"
if [ -d "captura-rede-java" ]; then

    echo "O repositorio do banco ja existe!"

else
    git clone "https://github.com/LowLatencyOrg/captura-rede-java.git"
fi

cd "$BASE_DIR/captura-rede-java"          
echo "Criando o Dockerfile..."
cat > Dockerfile <<'EOF'
FROM eclipse-temurin:25-jre
WORKDIR /app
COPY java-rede-1.0.jar /app/java-rede-1.0.jar
CMD ["java", "--enable-native-access=ALL-UNNAMED", "-jar", "/app/java-rede-1.0.jar"]
EOF

echo "Construindo a imagem Docker..."

echo "Criando e iniciando o container..."
cd "$HOME/Assistente-java-python" || exit 1
sudo env BASE_DIR="$BASE_DIR" SLACK_WEBHOOK_URL="$SLACK_WEBHOOK_URL" docker compose \
    -f dockerCompose-java.yaml \
    up -d --build

if [ $? -ne 0 ]; then
    echo "Erro ao iniciar a API."
    exit 1
fi

echo "Verificando os arquivos do projeto..."
ls -la

cd "$BASE_DIR"
echo "Iniciando instalação do Python"

echo "Baixando os arquivos do script Python"
if [ -d "ETL-lowlatency" ]; then

    echo "O repositorio do banco ja existe!"

else
    git clone "https://github.com/LowLatencyOrg/ETL-lowlatency.git"
fi

cd "$BASE_DIR/ETL-lowlatency"
echo "Criando o Dockerfile..."
cat > Dockerfile <<'EOF'
FROM python:3.12-slim
WORKDIR /app
COPY ./requirements.txt /app/requirements.txt
RUN pip install --no-cache-dir -r requirements.txt requests
COPY . /app
CMD ["python", "script-captura.py"]
EOF

echo "Construindo a imagem Docker..."

echo "Criando e iniciando o container..."

cd "$HOME/Assistente-java-python" || exit 1
sudo env BASE_DIR="$BASE_DIR" SLACK_WEBHOOK_URL="$SLACK_WEBHOOK_URL" docker compose \
    -f dockerCompose-python.yaml \
    up -d --build

if [ $? -ne 0 ]; then
    echo "Erro ao iniciar a API."
    exit 1
fi

if [ $? -eq 0 ]; then
    echo "Client executado com sucesso!"
else
    echo "Erro ao executar o client."
    exit 1
fi
















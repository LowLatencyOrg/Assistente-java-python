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

mkdir -p "$HOME/low-latency"
cd "$HOME/low-latency"

echo "Iniciando isntalação do Java"

echo "Baixando os arquivos do client.JAR"
if [ -d "captura-rede-java" ]; then

    echo "O repositorio do banco ja existe!"

else
    git clone "https://github.com/LowLatencyOrg/captura-rede-java.git"
fi

cd "$HOME/low-latency/captura-rede-java"          
echo "Criando o Dockerfile..."

cat > Dockerfile <<'EOF'
FROM eclipse-temurin:21-jre
WORKDIR /app
COPY java-rede-1.0.jar /app/java-rede-1.0.jar
CMD ["java", "-jar", "/app/java-rede-1.0.jar"]
EOF

echo "Construindo a imagem Docker..."

echo "Criando e iniciando o container..."

if [ $? -eq 0 ]; then
    echo "Client executado com sucesso!"
else
    echo "Erro ao executar o client."
    exit 1
fi

echo "Verificando os arquivos do projeto..."
ls -la

cd "$HOME/low-latency"
echo "Iniciando instalação do Python"

echo "Baixando os arquivos do script Python"
if [ -d "ETL-lowlatency" ]; then

    echo "O repositorio do banco ja existe!"

else
    git clone "https://github.com/LowLatencyOrg/ETL-lowlatency.git"
fi

cd "$HOME/low-latency/ETL-lowlatency"
echo "Criando o Dockerfile..."

cat > Dockerfile <<'EOF'
FROM python:3.12-slim
WORKDIR /app
COPY requirements.txt /app/requirements.txt]
RUN pip install --no-cache-dir -r requirements.txt
COPY . /app
CMD ["python", "main.py"]
EOF

cho "Construindo a imagem Docker..."

echo "Criando e iniciando o container..."

if [ $? -eq 0 ]; then
    echo "Client executado com sucesso!"
else
    echo "Erro ao executar o client."
    exit 1
fi
















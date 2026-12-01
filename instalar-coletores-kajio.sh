#!/usr/bin/env bash
set -Eeuo pipefail

falhar() {
    printf '%s\n' "$*" >&2
    exit 1
}

[[ $(uname -s) == Linux ]] || falhar "Execute este script em um host Linux."
SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
BASE_DIR=${BASE_DIR:-"$HOME/low-latency"}
HOST_DISK_PATH=${HOST_DISK_PATH:-/}
[[ -d "$HOST_DISK_PATH" ]] || falhar "Diretório de disco inexistente: $HOST_DISK_PATH"
export HOST_DISK_PATH
HOST_DISK_PATH=$(realpath -- "$HOST_DISK_PATH")

mkdir -p -- "$BASE_DIR"
BASE_DIR=$(cd -- "$BASE_DIR" && pwd)
admin=()
if (( EUID != 0 )); then
    admin=(sudo)
fi

pacotes=()
if ! command -v git >/dev/null; then
    pacotes+=(git)
fi
if ! command -v docker >/dev/null; then
    pacotes+=(docker.io)
fi
if ! docker compose version >/dev/null 2>&1 && ! "${admin[@]}" docker compose version >/dev/null 2>&1; then
    pacotes+=(docker-compose-v2)
fi
if ! docker buildx version >/dev/null 2>&1 && ! "${admin[@]}" docker buildx version >/dev/null 2>&1; then
    pacotes+=(docker-buildx)
fi
if (( ${#pacotes[@]} > 0 )); then
    printf 'Instalando pacotes: %s\n' "${pacotes[*]}"
    "${admin[@]}" apt-get update
    "${admin[@]}" apt-get install -y "${pacotes[@]}"
fi

obter_repositorio() {
    local nome=$1
    local url=$2
    if [[ -d "$SCRIPT_DIR/$nome" ]]; then
        printf '%s\n' "$SCRIPT_DIR/$nome"
        return
    fi
    if [[ ! -d "$BASE_DIR/$nome" ]]; then
        git clone -- "$url" "$BASE_DIR/$nome" >&2 || return
    fi
    printf '%s\n' "$BASE_DIR/$nome"
}

java_repo=$(obter_repositorio captura-rede-java https://github.com/LowLatencyOrg/captura-rede-java.git)
python_repo=$(obter_repositorio ETL-lowlatency https://github.com/LowLatencyOrg/ETL-lowlatency.git)
java_client="$java_repo/client-java-kajio"
python_script="$python_repo/script-python-kajio.py"
[[ -f "$java_client/pom.xml" && -d "$java_client/src" ]] || falhar "Cliente Java ausente em $java_client"
[[ -f "$python_script" && -f "$python_repo/requirements.txt" ]] || falhar "Coletor Python ou requirements.txt ausente em $python_repo"

if [[ -z ${JAVA_CONFIG:-} ]]; then
    JAVA_CONFIG="$java_client/config/application.properties"
    if [[ ! -e "$JAVA_CONFIG" && ! -L "$JAVA_CONFIG" ]]; then
        mkdir -p -- "${JAVA_CONFIG%/*}"
        (
            umask 077
            set -o noclobber
            cat > "$JAVA_CONFIG" <<'PROPERTIES'
# Use a URL JDBC completa, por exemplo jdbc:mysql://servidor:3306/banco
db.url=PREENCHER
db.user=PREENCHER
db.password=PREENCHER

# Use os IDs cadastrados no MySQL e o nome da interface do host (ip -br link).
monitor.server-id=PREENCHER
monitor.component-id=PREENCHER
monitor.interface=PREENCHER
monitor.interval-seconds=3
monitor.threshold-refresh-seconds=300

alert.id.normal=PREENCHER
alert.id.warning=PREENCHER
alert.id.critical=PREENCHER

metric.bytes-sent.id=PREENCHER
metric.bytes-sent.unit-id=PREENCHER
metric.bytes-received.id=PREENCHER
metric.bytes-received.unit-id=PREENCHER
metric.dropped-packets.id=PREENCHER
metric.dropped-packets.unit-id=PREENCHER
metric.error-packets.id=PREENCHER
metric.error-packets.unit-id=PREENCHER
PROPERTIES
        )
        falhar "Modelo criado em $JAVA_CONFIG. Preencha os campos e execute este assistente novamente."
    fi
fi
[[ -f "$JAVA_CONFIG" && -r "$JAVA_CONFIG" ]] || falhar "Arquivo de configuração Java ausente ou sem leitura: $JAVA_CONFIG"
if grep -Eq '^[[:space:]]*(db|monitor|alert|metric)\.[^=]*=[[:space:]]*PREENCHER[[:space:]]*$' "$JAVA_CONFIG"; then
    falhar "Substitua os campos PREENCHER em $JAVA_CONFIG e execute este assistente novamente."
fi
export JAVA_CONFIG
JAVA_CONFIG=$(realpath -- "$JAVA_CONFIG")

docker_cmd=(docker)
if ! docker info >/dev/null 2>&1 && ! "${admin[@]}" docker info >/dev/null 2>&1; then
    "${admin[@]}" systemctl enable --now docker
fi
if ! docker info >/dev/null 2>&1 || ! docker compose version >/dev/null 2>&1 || ! docker buildx version >/dev/null 2>&1; then
    docker_cmd=("${admin[@]}" docker)
fi
"${docker_cmd[@]}" info >/dev/null
"${docker_cmd[@]}" compose version >/dev/null
"${docker_cmd[@]}" buildx version >/dev/null

contexto=$(mktemp -d)
trap 'rm -rf -- "$contexto"' EXIT
mkdir -- "$contexto/java" "$contexto/python"
cp -- "$java_client/pom.xml" "$contexto/java/"
cp -R -- "$java_client/src" "$contexto/java/"
cp -- "$python_script" "$python_repo/requirements.txt" "$contexto/python/"

cat > "$contexto/java/Dockerfile" <<'DOCKERFILE'
FROM maven:3.9-eclipse-temurin-21 AS build
WORKDIR /build
COPY pom.xml .
COPY src ./src
RUN mvn -B -ntp package org.apache.maven.plugins:maven-dependency-plugin:3.8.1:copy-dependencies \
    -DincludeScope=runtime -DoutputDirectory=/build/runtime/lib \
    && cp target/lowlatency-network-client-1.0.0.jar /build/runtime/client.jar

FROM eclipse-temurin:21-jre
WORKDIR /app
COPY --from=build /build/runtime/ ./
CMD ["java", "--enable-native-access=ALL-UNNAMED", "-cp", "/app/client.jar:/app/lib/*", "br.com.lowlatency.clientrede.Main", "/config/application.properties"]
DOCKERFILE

# O checkout remoto anterior ainda importa python-dotenv.
if grep -q '^from dotenv import ' "$python_script"; then
    printf '\npython-dotenv\n' >> "$contexto/python/requirements.txt"
fi

cat > "$contexto/python/Dockerfile" <<'DOCKERFILE'
FROM python:3.12-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY script-python-kajio.py .
CMD ["python", "-u", "script-python-kajio.py"]
DOCKERFILE

cat > "$contexto/compose.yaml" <<'COMPOSE'
services:
  java:
    build: ./java
    network_mode: host
    restart: unless-stopped
    volumes:
      - type: bind
        source: ${JAVA_CONFIG:?}
        target: /config/application.properties
        read_only: true
        bind:
          create_host_path: false

  python:
    build: ./python
    network_mode: host
    pid: host
    restart: unless-stopped
    environment:
      DISK_PATH: /host-disk
    volumes:
      - type: bind
        source: ${HOST_DISK_PATH:?}
        target: /host-disk
        read_only: true
        bind:
          create_host_path: false
COMPOSE

compose=(docker compose --project-name lowlatency-kajio -f "$contexto/compose.yaml")
if [[ ${docker_cmd[0]} == sudo ]]; then
    compose=(sudo env "JAVA_CONFIG=$JAVA_CONFIG" "HOST_DISK_PATH=$HOST_DISK_PATH" "${compose[@]}")
fi
printf 'Construindo imagens e iniciando os coletores...\n'
"${compose[@]}" up --build --wait --wait-timeout 60
"${compose[@]}" ps

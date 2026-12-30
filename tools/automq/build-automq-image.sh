#!/bin/bash

# AutoMQ Strimzi Build Script
# Usage: build-automq-strimzi.sh <AUTOMQ_VERSION> <AUTOMQ_URL> <KAFKA_VERSION> <DOCKER_ORG> <PROJECT_NAME>

set -eo pipefail

ROOT_DIR=$(pwd)

if [ $# -ne 5 ]; then
    exit 1
fi

AUTOMQ_VERSION="$1"
AUTOMQ_URL="$2"
KAFKA_VERSION="$3"
DOCKER_ORG="$4"
PROJECT_NAME="$5"

export DOCKER_ORG="$DOCKER_ORG"
export DOCKER_TAG="${AUTOMQ_VERSION}-strimzi"
export PROJECT_NAME="$PROJECT_NAME"

echo "Updating Strimzi Configuration..."

export KAFKA_VERSION AUTOMQ_URL
if ! yq eval -e '.[] | select(.version == strenv(KAFKA_VERSION))' kafka-versions.yaml >/dev/null; then
    echo "Unknown Kafka version: $KAFKA_VERSION in kafka-versions.yaml" >&2
    exit 1
fi

AUTOMQ_CHECKSUM=$(curl -fsSL "$AUTOMQ_URL" | sha512sum | cut -d' ' -f1)
export AUTOMQ_CHECKSUM

# Only build the requested AutoMQ distribution.
yq eval -i '
    .[].supported = false |
    .[].default = false |
    (.[] | select(.version == strenv(KAFKA_VERSION))) |= (
        .url = strenv(AUTOMQ_URL) |
        .checksum = strenv(AUTOMQ_CHECKSUM) |
        .supported = true |
        .default = true
    )
' kafka-versions.yaml

echo "Preparing Strimzi Image Environment..."

mvn clean install -DskipTests
make -C docker-images/artifacts java_build
cd ./docker-images/artifacts/binaries/kafka/archives/
mv "automq-${AUTOMQ_VERSION}_kafka-${KAFKA_VERSION}.tgz" "kafka_2.13-${KAFKA_VERSION}.tgz"
mv "automq-${AUTOMQ_VERSION}_kafka-${KAFKA_VERSION}.tgz.sha512" "kafka_2.13-${KAFKA_VERSION}.tgz.sha512"
cd ..

IGNORE_LIST="gson-2.9.0.jar
gson-2.10.1.jar
guava-32.0.1-jre.jar
guava-32.1.3-jre.jar
prometheus-metrics-config-1.3.1.jar
prometheus-metrics-config-1.3.6.jar
prometheus-metrics-exposition-formats-1.3.1.jar
prometheus-metrics-exposition-textformats-1.3.6.jar
prometheus-metrics-exporter-common-1.3.1.jar
prometheus-metrics-exporter-common-1.3.6.jar
prometheus-metrics-exporter-httpserver-1.3.1.jar
prometheus-metrics-exporter-httpserver-1.3.6.jar
prometheus-metrics-model-1.3.1.jar
prometheus-metrics-model-1.3.6.jar
spotbugs-annotations-4.7.2.jar
spotbugs-annotations-4.8.6.jar
snakeyaml-2.2.jar
snakeyaml-2.5.jar"
printf "%s\n" "$IGNORE_LIST" >> "${KAFKA_VERSION}.ignorelist"

echo "Building and Pushing Docker Images..."

cd "$ROOT_DIR"
for ARCH in arm64 amd64; do
    DOCKER_ARCHITECTURE=$ARCH make -C docker-images/base docker_build
    DOCKER_ARCHITECTURE=$ARCH make -C docker-images/kafka-based docker_build docker_tag docker_push
    DOCKER_ARCHITECTURE=$ARCH make -C docker-images/kafka-based docker_amend_manifest
done
make -C docker-images/kafka-based docker_push_manifest

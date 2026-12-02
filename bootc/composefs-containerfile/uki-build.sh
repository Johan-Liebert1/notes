#!/bin/bash

set -eux

FINAL_NAME=$1
CONTAINERFILE=$2
UPGRADE=$3

if [[ "$CONTAINERFILE" == *sealed* ]]; then
    SEALED=true
else
    SEALED=false
fi

mkdir -p tmp/sysroot/composefs
SECUREBOOT_KEYS=()

if [[ $SEALED == "true" ]]; then
    secureboot_script=$(find /home/*/notes/virtual-machines -type f -name 'secureboot.sh')
    $secureboot_script
    SECUREBOOT_KEYS=("--secret=id=secureboot_key,src=secureboot/db.key" "--secret=id=secureboot_cert,src=secureboot/db.crt")
fi

if [[ $CONTAINERFILE == *Containerfile.uki.bootc* ]]; then
    sudo rm -fv /tmp/Containerfile.uki
    sudo cp "$CONTAINERFILE" /tmp/Containerfile.uki
    CONTAINERFILE=/tmp/Containerfile.uki

    sudo sed -i "s;{{update}};$UPGRADE;g" "$CONTAINERFILE"
fi

# shellcheck disable=SC2086
sudo podman build \
    --iidfile=tmp/STEP1.iid \
    --pull=never \
    --net=host \
    --security-opt label=type:unconfined_t \
    --target=step1 \
    "${SECUREBOOT_KEYS[@]}" \
    -f "$CONTAINERFILE" \
    -t "$FINAL_NAME-stage1" \
    .

STEP1_ID="$(cat tmp/STEP1.iid)"
sudo ./bootc internals cfs --repo tmp/sysroot/composefs init  --erofs-version 1
sudo ./bootc internals cfs --repo tmp/sysroot/composefs oci pull containers-storage:"${STEP1_ID}"
STEP1_IMAGE_FSVERITY="$(sudo ./bootc internals cfs --repo tmp/sysroot/composefs oci compute-id --bootable "containers-storage:${STEP1_ID}" | tail -1)"

sudo podman build \
    --iidfile=tmp/final.iid \
    --net=host \
    -t "$FINAL_NAME:latest" \
    --security-opt label=type:unconfined_t \
    "${SECUREBOOT_KEYS[@]}" \
    --build-context=step1="container-image://${STEP1_ID}" \
    --build-arg=COMPOSEFS_FSVERITY="${STEP1_IMAGE_FSVERITY/I::IS_MUTATING: true\\n/}" \
    --label=containers.composefs.fsverity="${STEP1_IMAGE_FSVERITY}" \
    -f "$CONTAINERFILE" \
    .

FINAL_NAME_WO_LOCALHOST=${FINAL_NAME/localhost/}
sudo podman tag "$FINAL_NAME:latest" "localhost:5000${FINAL_NAME_WO_LOCALHOST}"
sudo podman push "localhost:5000${FINAL_NAME_WO_LOCALHOST}"

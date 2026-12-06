#!/bin/bash

set -xeu

echo "" > /etc/containers/registries.conf
cat >> /etc/containers/registries.conf <<-EOF
        [[registry]]
        location = "localhost:5000"
        insecure = true
EOF

kargs=()

if [[ $IMAGE != *uki* ]]; then
    true
    kargs+=(--karg)
    kargs+=("console=ttyS0,115000n")
    
    kargs+=(--karg)
    kargs+=("enforcing=0")
    
    kargs+=(--karg)
    kargs+=("audit=0")

    kargs+=(--karg)
    kargs+=("stupid=karg")

    kargs+=(--karg-delete)
    kargs+=("stupid")

    # kargs+=(--karg)
    # kargs+=("ignition.platform.id=qemu")
    #
    # kargs+=(--karg)
    # kargs+=("ignition.firstboot")
fi

COMPOSEFS=$1
INSECURE=$2
BOOTLOADER=$3
FILESYSTEM=$4

if [[ $COMPOSEFS == "true" ]]; then
    options+=("--composefs-backend")
    options+=("--bootloader=$BOOTLOADER")
    options+=("--filesystem=$FILESYSTEM")

    # options+=("--global-uki-addon=fav-cmdline")
    # options+=("--global-uki-addon=global-unchanging")
    # options+=("--uki-addon=cmdline-extend")
    # options+=("--uki-addon=local-cfs-cmdline")
    options+=("--uki-addon=ignition")
    options+=("--uki-addon=local-cmdline-update")
    # options+=("--global-uki-addon=global-cfs-cmdline")
else
    options=("--filesystem=$FILESYSTEM")
fi

if [[ $INSECURE == "true" ]]; then
    options+=("--allow-missing-verity")
fi

# --source-imgref "oci-archive:/output/bazzite.tar" \
    # --source-imgref "docker://quay.io/fedora/fedora-bootc:44" \

# --source-imgref "containers-storage:$IMAGE" \

bootc install to-disk \
    --target-imgref "${IMAGE/localhost/localhost}"  \
    "${options[@]}" \
    --generic-image --run-repart --via-loopback --wipe \
    "${kargs[@]}" \
    /output/test.img

#!/bin/bash

set -eux

STREAM="stable"

IGNITION_CONFIG=$(find /home/*/notes/virtual-machines/launch -type f -name ignition.ign)
IMAGE="$HOME/notes/bootc/test.img"
VM_NAME="composefs-only"
VCPUS="2"
RAM_MB="2048"
STREAM="stable"
DISK_GB="10"
SECUREBOOT=false
ARCH="x86_64"
BIOS=false
TPM_PASSTHROUGH=false
CONTAINERS_STORAGE_SHARE=()
# Custom Secure Boot keys (PK/KEK/db) from secureboot.sh; UKI is signed with db.key
SB_KEYS="$HOME/notes/bootc/composefs-containerfile/secureboot"

# For x86 / aarch64,
# Can be found at
#
# sys/firmware/qemu_fw_cfg/by_name/opt/com.coreos/

IGNITION_DEVICE_ARG=()

if [[ -f "${IGNITION_CONFIG}" ]]; then
    IGNITION_DEVICE_ARG=(--qemu-commandline="-fw_cfg name=opt/com.coreos/config,file=${IGNITION_CONFIG}")
fi

# <qemu:commandline>
#   <qemu:arg value='-fw_cfg'/>
#   <qemu:arg value='name=opt/com.coreos/config,file=/home/pragyan/notes/virtual-machines/launch/ignition.ign'/>
# </qemu:commandline>

while [ ! -z "${1:-}" ]; do
    case "$1" in
        "--vm-name" )
            VM_NAME="$2"
            shift
            shift
        ;;

        "--image" )
            IMAGE="$2"
            shift
            shift
        ;;

        "--size" )
            DISK_GB="$2"
            shift
            shift
        ;;

        "--memory" )
            RAM_MB="$2"
            shift
            shift
        ;;

        "--no-ign" )
            IGNITION_DEVICE_ARG=()
            shift
        ;;

        "--secureboot" )
            SECUREBOOT=true
            shift
        ;;

        "--sb-keys" )
            SB_KEYS="$2"
            shift
            shift
        ;;

        "--arch" )
            ARCH="$2"
            shift
            shift
        ;;

        "--bios" )
            BIOS=true
            shift
        ;;

        "--host-tpm" )
            TPM_PASSTHROUGH=true
            shift
        ;;

        "--share-cont-store" )
            CONTAINERS_STORAGE_SHARE=("--filesystem" "/var/lib/containers,containers,driver.type=virtiofs")
            shift
        ;;

        * )
            echo "Argument $1 not understood"
            exit 1
        ;;
    esac
done

set -ex

# Setup the correct SELinux label to allow access to the config
if which chcon; then
    if [[ -f "$IGNITION_CONFIG" ]]; then
        chcon --verbose --type svirt_home_t ${IGNITION_CONFIG}
    fi
fi

# OVMF paths for secure boot
if [[ "${ARCH}" == "aarch64" ]]; then
    OVMF_CODE="/usr/share/AAVMF/AAVMF_CODE.fd"
    OVMF_VARS="$HOME/.local/share/libvirt/nvram/${VM_NAME}_VARS.fd"
    OVMF_VARS_TEMPLATE="/usr/share/AAVMF/AAVMF_VARS.fd"
    # Empty varstore to enroll our keys into
    OVMF_VARS_EMPTY="/usr/share/AAVMF/AAVMF_VARS.fd"
else
    OVMF_CODE="/usr/share/OVMF/OVMF_CODE.secboot.fd"
    OVMF_VARS="$HOME/.local/share/libvirt/nvram/${VM_NAME}_VARS.fd"
    OVMF_VARS_TEMPLATE="/usr/share/OVMF/OVMF_VARS.secboot.fd"
    # Empty varstore to enroll our keys into
    OVMF_VARS_EMPTY="/usr/share/OVMF/OVMF_VARS.fd"
fi

mkdir -p "$(dirname $OVMF_VARS)"
if [[ "${SECUREBOOT}" == "true" ]]; then
    # Enroll our own PK/KEK/db so the firmware trusts our db.key-signed UKI
    # (stock varstore only has Microsoft's certs). Only public .crt needed.
    guid="$(cat "${SB_KEYS}/GUID.txt")"
    virt-fw-vars \
        --input  "${OVMF_VARS_EMPTY}" \
        --output "$OVMF_VARS" \
        --set-pk  "$guid" "${SB_KEYS}/PK.crt" \
        --add-kek "$guid" "${SB_KEYS}/KEK.crt" \
        --add-db  "$guid" "${SB_KEYS}/db.crt" \
        --secure-boot
elif [[ "${ARCH}" == "aarch64" ]]; then
    cp /usr/share/AAVMF/AAVMF_VARS.fd "$OVMF_VARS"
else
    cp /usr/share/OVMF/OVMF_VARS.fd "$OVMF_VARS"
fi

args=()
if [[ "${SECUREBOOT}" == "true" ]]; then
    loader="loader=${OVMF_CODE},loader.readonly=yes,loader.type=pflash"
    nvram="nvram=${OVMF_VARS},nvram.template=${OVMF_VARS_TEMPLATE},loader_secure=yes"
    features="firmware.feature0.name=secure-boot,firmware.feature0.enabled=yes,firmware.feature1.name=enrolled-keys,firmware.feature1.enabled=yes"

    args+=("--boot")
    args+=("uefi,${loader},${nvram},${features}")
    args+=("--tpm")
    args+=("backend.type=emulator,backend.version=2.0,model=tpm-tis")
elif [[ $BIOS == false ]]; then
    args+=("--boot")
    args+=("uefi,firmware.feature0.name=secure-boot,firmware.feature0.enabled=no")
fi

if [[ "${TPM_PASSTHROUGH}" == "true" ]]; then
    args+=("--tpm" "/dev/tpm0")
fi

# --boot loader=/usr/share/OVMF/OVMF_CODE.fd,loader.readonly=yes,loader.secure=no,nvram=/home/pragyan/.local/share/libvirt/nvram/${VM_NAME}_VARS.fd \

if [[ "$IMAGE" == *.img ]]; then
    disk=(--disk="path=${IMAGE},format=raw")
else
    disk=(--disk="size=${DISK_GB},backing_store=${IMAGE}")
fi

CONNECT="qemu:///session"

if [[ $(whoami) == "root" ]]; then
    CONNECT="qemu:///system"
fi

virt_install_args=(
    --connect="$CONNECT"
    --name="${VM_NAME}"
    --vcpus="${VCPUS}"
    --memory="${RAM_MB}"
    --os-variant="fedora-coreos-$STREAM"
    --import --nographics
    --network bridge=virbr0
    "--memorybacking=source.type=memfd,access.mode=shared"
    "${CONTAINERS_STORAGE_SHARE[@]}"
)

if [[ "${ARCH}" == "aarch64" ]]; then
    virt_install_args+=(--arch=aarch64)
fi

virt-install \
    "${virt_install_args[@]}" \
    "${disk[@]}" \
    "${args[@]}" \
    "${IGNITION_DEVICE_ARG[@]}"

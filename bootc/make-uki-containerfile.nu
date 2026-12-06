export def is_composefs [] {
    let st = bootc status --json | from json
    $st.status.booted.composefs? != null
}

def make_uki_containerfile [containerfile: string, --addon-cmds: string = ""] {
    let is_cfs = (is_composefs)

    if not $is_cfs {
        return $containerfile
    }

    let st = bootc status --json | from json
    let is_uki = ($st.status.booted.composefs.bootType | str downcase) == "uki"

    if not $is_uki {
        return $containerfile
    }

    let allow_missing_verity = if $st.status.booted.composefs.missingVerityAllowed {
        "--allow-missing-verity"
    } else {
        ""
    }

    let seal_state = "unsealed"

    let uki_stuff = $"
        FROM base as kernel
        RUN <<-EOF
            kver=$\(bootc container inspect --rootfs / --json | jq -r '.kernel.version'\)
            bootc internals uki extract /boot/EFI/Linux/$kver.efi /boot
        EOF

        FROM base as base-final
        RUN rm -rf /boot/EFI/Linux/*.efi

        FROM base as sealed-uki
        RUN --network=none --mount=type=tmpfs,target=/run --mount=type=tmpfs,target=/tmp \\
            --mount=type=bind,from=base-final,src=/,target=/run/target \\
            --mount=type=bind,from=kernel,src=/,target=/run/kernel <<-EOF

              kver=$\(bootc container inspect --rootfs /run/kernel --json | jq -r '.kernel.version'\)

              /var/seal-uki \\
                  --target /run/target \\
                  --output /out \\
                  --secrets /run/secrets ($allow_missing_verity) \\
                  --kernel-dir /run/kernel/boot/${kver} \\
                  --write-dumpfile-to /out/${kver}.dump \\
                  --seal-state ($seal_state)

                ($addon_cmds)
        EOF

        FROM base-final

        # Copy the sealed UKI and finalize the image remove raw kernel, create symlinks
        RUN --network=none --mount=type=tmpfs,target=/run --mount=type=tmpfs,target=/tmp \\
            --mount=type=bind,from=sealed-uki,src=/,target=/run/sealed-uki \\
            --mount=type=bind,from=kernel,src=/,target=/run/kernel \\
            /var/finalize-uki /run/sealed-uki/out $\(bootc container inspect --rootfs /run/kernel --json | jq -r '.kernel.version'\)
    " | lines | each { str trim } | str join "\n"

    return $"($containerfile)\n($uki_stuff)"
}

def main [first_arg: string] {
  let containerfile = open $first_arg

  make_uki_containerfile $containerfile | save $"($first_arg)-uki"
}

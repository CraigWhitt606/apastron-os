#!/usr/bin/env bash
# shellcheck disable=SC2034
# archiso profile. ci/build-iso.sh fills in @SNAPSHOT_ID@ and merges this over
# Arch's releng profile.

iso_name="apastron"
iso_label="APASTRON_@SNAPSHOT_ID@"
iso_publisher="ApastronOS"
iso_application="ApastronOS Live/Install"
iso_version="@SNAPSHOT_ID@"
install_dir="arch"
buildmodes=('iso')
# UEFI only: the installer and Limine setup require UEFI.
bootmodes=('uefi.systemd-boot')
arch="x86_64"
pacman_conf="pacman.conf"
airootfs_image_type="squashfs"
airootfs_image_tool_options=('-comp' 'zstd' '-Xcompression-level' '19' '-b' '1M')
file_permissions=(
  ["/etc/shadow"]="0:0:400"
  ["/etc/gshadow"]="0:0:400"
  ["/root"]="0:0:750"
  ["/usr/lib/apastron/live/live-setup"]="0:0:755"
)

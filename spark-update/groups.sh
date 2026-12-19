# groups.sh: the one list that sorts every package into a group, by name.
#
# preflight.sh and rehearse.sh get it put in front of them by run-preflight.sh.
# update-template.sh gets it pasted in at its @GROUPS@ line when the skill
# fills the template. Change it here only.
#
# The five groups:
#   kernel   - the kernel, the GPU driver and anything that changes how the box boots
#   firmware - firmware and the tools that write it (held in every lane)
#   docker   - Docker and the NVIDIA container toolkit (held in every lane)
#   base     - what can cut the Spark off the network, change how it starts
#              or a two-Spark job off the cable: NetworkManager, netplan,
#              cloud-init (and NVIDIA's add-on to it), systemd, tailscale,
#              NCCL, the DGX OS release package and the DGX OTA meta package
#              (which pulls in the cloud-init add-on and a boot package).
#              Kept out of lane1; travels with lane2 (decided 2026-11-21).
#   other    - everything else: what lane1 updates. openssh is here: it
#              faces the network and its security fixes go in with lane1
#              (decided 2026-11-21).
#
# The order matters, the first match wins:
#  - the container toolkit's libnvidia-container goes to Docker, not driver;
#  - nvidia-firmware-580-* is the GPU's own firmware, shipped with the driver
#    and tied to its exact version, so it goes with the driver;
#  - nvidia-spark-grub-* and nvidia-spark-initcall-* change how the box boots,
#    so they go with the kernel;
#  - systemd's own pieces (udev, libsystemd0, libudev1, libpam-systemd,
#    libnss-systemd) carry exact-version ties to systemd, so they go together;
#  - openssh (openssh-*, ssh) and libssh-4 are in other;
#  - linux-libc-dev and linux-tools-common are Ubuntu's generic userspace
#    headers and tools (6.8 line), not the running kernel: other;
#  - NVIDIA's other DGX packages (telemetry, settings, repo keys, ...) are
#    not the driver: other.
group_of() {
  case "$1" in
    docker*|containerd*|runc|moby-*|nvidia-container*|libnvidia-container*) echo docker ;;
    nvidia-firmware-*) echo kernel ;;
    linux-firmware*|*-firmware|*-firmware-*|*firmware-manager*|fwupd*|libfwupd*|mlnx-fw*|mft|mft-*|mstflint*|*fw-updater*|*-fwupd*) echo firmware ;;
    network-manager*|libnm0|gir1.2-nm-*) echo base ;;
    netplan*|libnetplan*|python3-netplan) echo base ;;
    cloud-init*|nvidia-spark-cloud-init*) echo base ;;
    systemd*|libsystemd*|libpam-systemd|libnss-systemd|udev|libudev1) echo base ;;
    tailscale*) echo base ;;
    libnccl*) echo base ;;
    dgx-release|dgx-spark-ota-update-meta) echo base ;;
    linux-libc-dev|linux-tools-common) echo other ;;
    linux-image*|linux-headers*|linux-modules*|linux-nvidia*|linux-tools*|linux-cloud-tools*|linux-buildinfo*|linux-objects*|linux-signed*|linux-generic*|linux-hwe*) echo kernel ;;
    nvidia-spark-grub*|nvidia-spark-initcall*) echo kernel ;;
    *-580|*-580-*|nvidia-driver-*|nvidia-kernel-*|nvidia-utils-*|nvidia-compute-utils-*|xserver-xorg-video-nvidia*|cuda-drivers*|*nvidia*590*) echo kernel ;;
    *) echo other ;;
  esac
}

# What each lane keeps still (holds while it runs). lane3 touches no packages.
#   lane1: kernel, firmware, docker, base
#   lane2: firmware, docker (it updates the kernel, the driver and base)
kept_out() {   # kept_out <lane> <group>: true if the lane keeps that group still
  case "$2" in
    firmware|docker) return 0 ;;
    kernel|base) [ "$1" = lane1 ] ;;
    *) return 1 ;;
  esac
}

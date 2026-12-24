{
  final,
  prev,
  inputs,
  versions,
}:
let
  models = [
    "4"
    "5"
  ];
  kernelVersion = versions.kernel;
  mkLinuxPackages =
    rpiModel:
    final.linuxPackagesFor (
      final.callPackage "${inputs.nixos-raspberrypi}/pkgs/linux-rpi/package.nix" {
        inherit rpiModel;
        autoModules = false;
        modDirVersion = kernelVersion.modDirVersion;
        tag = kernelVersion.tag;
        srcHash = kernelVersion.srcHash;
        structuredExtraConfig =
          with prev.lib;
          with prev.lib.kernel;
          {
            # Subsystem Stripping (Cameras, Sound, Pi HATs, Sensors, 3D)
            MEDIA_SUPPORT = mkForce no;
            SOUND = mkForce no;
            SND = mkForce no;
            IIO = mkForce no;
            FB_TFT = mkForce no;
            INPUT_TOUCHSCREEN = mkForce no;
            INPUT_JOYSTICK = mkForce no;
            DRM_V3D = mkForce no;
            BT = mkForce no;
            STAGING = mkForce no;
            NFC = mkForce no;
            CAN = mkForce no;

            # Wireless. mkDefault rather than mkForce: this strips wifi (the Pi
            # 5's onboard BCM43455 included) by default, but a consumer can
            # re-enable it with a plain value, e.g. a boot.kernelPatches entry
            # carrying structuredExtraConfig = { CFG80211 = lib.kernel.yes; }.
            CFG80211 = mkDefault no;

            # Server Optimizations
            PREEMPT_NONE = mkForce yes;
            HZ_250 = mkForce yes;
            TCP_CONG_BBR = mkForce yes;
            DEFAULT_BBR = mkForce yes;
            SUSPEND = mkForce no;
            HIBERNATION = mkForce no;

            # NixOS Initrd & Essential Core Drivers
            BLK_DEV_INITRD = mkForce yes;
            DEVTMPFS = mkForce yes;
            DEVTMPFS_MOUNT = mkForce yes;
            RD_GZIP = mkForce yes;
            RD_XZ = mkForce yes;
            RD_ZSTD = mkForce yes;
            EXT4_FS = mkForce yes;
            BTRFS_FS = mkForce yes;
            FAT_FS = mkForce yes;
            VFAT_FS = mkForce yes;
            NLS_CODEPAGE_437 = mkForce yes;
            NLS_ISO8859_1 = mkForce yes;
            OVERLAY_FS = mkForce module;
            BLK_DEV_NVME = mkForce yes;
            BLK_DEV_SD = mkForce yes;
            USB_STORAGE = mkForce yes;
            USB_UAS = mkForce yes;
            USB_XHCI_HCD = mkForce yes;
            USB_HID = mkForce yes;
            HID_GENERIC = mkForce yes;
            PCIE_BRCMSTB = mkForce yes;
            RESET_RASPBERRYPI = mkForce yes;
          };
      }
    );
in
let
  # Suffix like "7_3", derived from the minor version in modDirVersion so the
  # attribute names track versions.json after update-kernel bumps the kernel.
  kernelVersionTag = prev.lib.concatStringsSep "_" (
    prev.lib.take 2 (prev.lib.splitString "." kernelVersion.modDirVersion)
  );

  pkgAttrSet = prev.lib.listToAttrs (
    map (model: {
      name = "linuxPackages_rpi${model}_${kernelVersionTag}";
      value = mkLinuxPackages model;
    }) models
  );

  # Stable names that always point at the kernel currently pinned in
  # versions.json, so consumers never need to know the exact release.
  stableKernelNames = prev.lib.listToAttrs (
    map (model: {
      name = "linuxPackages_rpi${model}";
      value = pkgAttrSet."linuxPackages_rpi${model}_${kernelVersionTag}";
    }) models
  );
in
pkgAttrSet
// stableKernelNames
// {
  kernel-rpi4 = stableKernelNames.linuxPackages_rpi4.kernel;
  cpupower-rpi4 = stableKernelNames.linuxPackages_rpi4.cpupower;
  kernel-rpi5 = stableKernelNames.linuxPackages_rpi5.kernel;
  cpupower-rpi5 = stableKernelNames.linuxPackages_rpi5.cpupower;
}

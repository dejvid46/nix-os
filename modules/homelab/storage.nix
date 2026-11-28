# btrfs RAID1 (2 disky, label "nas"): subvolume "files" = data, "snapshots" = btrbk.
{ config, ... }:
let
  nas = config.homelab.nas;
  device = "/dev/disk/by-label/${nas.label}";
  # nofail: Pi nabootuje i bez disků; služby s RequiresMountsFor pak nenastartují.
  # Bez "degraded": při výpadku jednoho disku se FS nepřipojí (záměrně).
  opts = [ "noatime" "compress=zstd:1" "nofail" "x-systemd.device-timeout=30s" ];
in
{
  boot.supportedFilesystems = [ "btrfs" ];

  fileSystems.${nas.mountPoint} = {
    inherit device;
    fsType = "btrfs";
    options = [ "subvol=files" ] ++ opts;
  };

  fileSystems.${nas.rootMountPoint} = {
    inherit device;
    fsType = "btrfs";
    options = [ "subvolid=5" ] ++ opts;
  };

  # Najde a z druhé kopie RAID1 opraví poškozená data (bit rot)
  services.btrfs.autoScrub = {
    enable = true;
    interval = "monthly";
    fileSystems = [ nas.rootMountPoint ];
  };

  # Ochrana proti smazání/přepsání – RAID1 chrání jen proti smrti disku
  services.btrbk.instances.nas = {
    onCalendar = "hourly";
    settings = {
      timestamp_format = "long";
      snapshot_preserve_min = "2d";
      snapshot_preserve = "14d 8w 6m";
      volume.${nas.rootMountPoint} = {
        snapshot_dir = "snapshots";
        subvolume = "files";
      };
    };
  };
}

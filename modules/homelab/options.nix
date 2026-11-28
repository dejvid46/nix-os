# "API" home-lab produktu. Hodnoty se nastavují v hosts/<host>/configuration.nix.
{ lib, ... }:
let
  inherit (lib) mkOption types;
in
{
  options.homelab = {
    domain = mkOption {
      type = types.str;
      description = "Interní doména, aplikace běží na https://<app>.<domain>.";
    };
    lanIp = mkOption {
      type = types.str;
      description = "IP adresa serveru v LAN (DHCP rezervace v routeru).";
    };
    lanSubnet = mkOption {
      type = types.str;
      description = "Domácí síť, kterou Tailscale nabízí jako subnet route.";
    };
    lanInterface = mkOption {
      type = types.str;
      default = "end0";
    };
    adminUser = mkOption { type = types.str; };
    adminSshKeys = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Veřejné SSH klíče administrátora (přístup i bez dešifrovaných secrets).";
    };
    headscaleUrl = mkOption { type = types.str; };

    nas = {
      label = mkOption {
        type = types.str;
        default = "nas";
        description = "Label btrfs filesystému (RAID1 přes oba disky).";
      };
      mountPoint = mkOption {
        type = types.str;
        default = "/mnt/nas";
        description = "Subvolume 'files' – jediné místo pro uživatelská data.";
      };
      rootMountPoint = mkOption {
        type = types.str;
        default = "/mnt/.nas-root";
        description = "Top-level btrfs (subvolid=5) pro snapshoty a scrub.";
      };
    };

    apps = mkOption {
      default = { };
      description = "Aplikace publikované přes nginx na https://<name>.<domain> s certifikátem ze step-ca.";
      type = types.attrsOf (types.submodule {
        options = {
          port = mkOption { type = types.port; };
          websockets = mkOption {
            type = types.bool;
            default = false;
          };
          extraConfig = mkOption {
            type = types.lines;
            default = "";
          };
        };
      });
    };
  };
}

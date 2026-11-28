{ config, pkgs, ... }:
let
  h = config.homelab;
  root = h.nas.mountPoint;
in
{
  # Obsah: IDM_ADMIN_PASSWORD=<heslo>  (použije se při prvním startu)
  age.secrets.opencloudEnv.file = ../../secrets/opencloudEnv.age;

  services.opencloud = {
    enable = true;
    package = pkgs.opencloud-production; # 7.x, release 1× za ~6 měsíců
    url = "https://cloud.${h.domain}";
    address = "127.0.0.1";
    port = 9200;
    environmentFile = config.age.secrets.opencloudEnv.path;
    environment = {
      OC_INSECURE = "true";
      PROXY_TLS = "false"; # TLS terminuje nginx
      OC_LOG_LEVEL = "warn";

      # Soubory = normální soubory na RAID1, složka podle uživatelského jména
      STORAGE_USERS_DRIVER = "posix";
      STORAGE_USERS_ID_CACHE_STORE = "nats-js-kv";
      STORAGE_USERS_POSIX_ROOT = root;
      STORAGE_USERS_POSIX_PERSONAL_SPACE_PATH_TEMPLATE = "users/{{.User.Username}}";
      STORAGE_USERS_POSIX_WATCH_FS = "true"; # změny zvenku (scp, rsync) hned vidět
    };
  };

  systemd.services.opencloud = {
    unitConfig.RequiresMountsFor = [ root ]; # bez NAS nenastartuje
    path = [ pkgs.inotify-tools ]; # STORAGE_USERS_POSIX_WATCH_FS potřebuje inotifywait
    serviceConfig = {
      ReadWritePaths = [ root ]; # modul má ProtectSystem=strict
      ExecStartPre = "+${pkgs.coreutils}/bin/chown opencloud:opencloud ${root}";
    };
  };

  boot.kernel.sysctl."fs.inotify.max_user_watches" = 524288;

  homelab.apps.cloud = {
    port = 9200;
    websockets = true;
    extraConfig = ''
      client_max_body_size 0;
      proxy_buffering off;
      proxy_request_buffering off;
      proxy_read_timeout 3600s;
      proxy_send_timeout 3600s;
    '';
  };
}

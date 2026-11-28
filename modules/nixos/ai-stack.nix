{ config, pkgs, lib, ... }:
let
  headroom-volume = "/home/docker/headroom/";
  router-volume = "/home/docker/9router/";
  headroom-image = "ghcr.io/headroomlabs-ai/headroom:latest";
  router-image = "ghcr.io/decolua/9router:latest";
in {
  age.secrets.aiStackEnv.file = ../../secrets/aiStackEnv.age;

  systemd.tmpfiles.rules = [
    "d ${headroom-volume} 0755 root root -"
    "d ${router-volume} 0755 root root -"
  ];

  virtualisation.oci-containers.containers = {
    headroom = {
      image = headroom-image;
      autoStart = true;
      ports = [ "127.0.0.1:8787:8787" ];
      environmentFiles = [ config.age.secrets.aiStackEnv.path ];
      volumes = [ "${headroom-volume}:/app/data" ];
      cmd = [ "--host" "0.0.0.0" "--port" "8787" ];
    };

    "9router" = {
      image = router-image;
      autoStart = true;
      ports = [ "127.0.0.1:20128:20128" ];
      environmentFiles = [ config.age.secrets.aiStackEnv.path ];
      environment = {
        DATA_DIR = "/app/data";
        PORT = "20128";
        HOSTNAME = "0.0.0.0";
        HEADROOM_URL = "http://host.docker.internal:8787";
      };
      volumes = [ "${router-volume}:/app/data" ];
      dependsOn = [ "headroom" ];
    };
  };

  # Týdenní aktualizace :latest image. Start kontejneru nezávisí na internetu (pull = missing).
  systemd.services.ai-stack-update = {
    description = "Pull novych :latest image pro headroom a 9router";
    after = [ "network-online.target" "docker.service" ];
    wants = [ "network-online.target" ];
    path = [ config.virtualisation.docker.package config.systemd.package ];
    serviceConfig.Type = "oneshot";
    script = ''
      docker pull ${headroom-image}
      docker pull ${router-image}
      systemctl restart docker-headroom.service docker-9router.service
      docker image prune -f
    '';
  };
  systemd.timers.ai-stack-update = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "weekly";
      Persistent = true;
      RandomizedDelaySec = "1h";
    };
  };

  homelab.apps.ai = {
    port = 20128;
    extraConfig = ''
      proxy_buffering off;
      proxy_request_buffering off;
      proxy_cache off;
      chunked_transfer_encoding on;
      proxy_read_timeout 1000s;
    '';
  };
}

# homelab.apps.<name> = { port = …; }  →  https://<name>.<domain> (nginx + step-ca ACME)
{ config, lib, pkgs, ... }:
let
  h = config.homelab;
  fqdn = name: "${name}.${h.domain}";
in
{
  services.nginx = {
    enable = true;
    recommendedProxySettings = true;
    recommendedTlsSettings = true;
    recommendedOptimisation = true;
    recommendedGzipSettings = true;

    virtualHosts = lib.mapAttrs' (name: app:
      lib.nameValuePair (fqdn name) {
        forceSSL = true;
        enableACME = true; # server = step-ca (security.acme.defaults.server)
        locations."/" = {
          proxyPass = "http://127.0.0.1:${toString app.port}";
          proxyWebsockets = app.websockets;
          extraConfig = app.extraConfig;
        };
      }) h.apps;
  };

  # step-ca ověřuje HTTP-01 challenge proti tomuto stroji
  networking.hosts."127.0.0.1" = map fqdn (lib.attrNames h.apps);

  # Objednávka certifikátu až ve chvíli, kdy step-ca odpovídá (první boot)
  systemd.services = lib.mapAttrs' (name: _:
    lib.nameValuePair "acme-order-renew-${fqdn name}" {
      wants = [ "step-ca.service" ];
      after = [ "step-ca.service" ];
      preStart = ''
        ${pkgs.curl}/bin/curl -fsS --retry 30 --retry-delay 2 --retry-all-errors \
          https://127.0.0.1:9000/health > /dev/null
      '';
    }) h.apps;

  networking.firewall.allowedTCPPorts = [ 80 443 ];
}

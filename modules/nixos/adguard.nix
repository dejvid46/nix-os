{ config, ... }:
let
  h = config.homelab;
in
{
  services.adguardhome = {
    enable = true;
    settings.http.address = "127.0.0.1:8081"; # web UI jen přes nginx (https://adguard.<domain>)

    settings = {
      dns = {
        upstream_dns = [ "8.8.8.8" "1.1.1.1" ];
        bind_hosts = [ "0.0.0.0" ];
        port = 53;
      };

      filtering = {
        protection_enabled = true;
        filtering_enabled = true;

        parental_enabled = false;
        safe_search = {
          enabled = false;
        };

        # Jeden wildcard pro všechny homelab.apps – nová aplikace nepotřebuje DNS změnu
        rewrites = [
          { domain = "*.${h.domain}"; answer = h.lanIp; enabled = true; }
          { domain = h.domain; answer = h.lanIp; enabled = true; }
        ];
      };

      filters = [
        {
          enabled = true;
          id = 1;
          name = "AdGuard DNS filter";
          url = "https://adguardteam.github.io/HostlistsRegistry/assets/filter_1.txt";
        }
        {
          enabled = true;
          id = 2;
          name = "StevenBlack Hosts";
          url = "https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts";
        }
        {
          enabled = true;
          id = 3;
          name = "OISD (Big)";
          url = "https://big.oisd.nl";
        }
      ];
    };
  };

  homelab.apps.adguard = { port = 8081; };

  networking.firewall.allowedTCPPorts = [ 53 ];
  networking.firewall.allowedUDPPorts = [ 53 ];
}

{ config, pkgs, ... }: {
  services.tailscale = {
    enable = true;
    # ip_forward + rp_filter pro exit node / subnet router
    useRoutingFeatures = "server";
    # Aplikuje se přes `tailscale set` při každém startu – routy jsou v gitu, ne v ruční paměti.
    # Registrace zůstává ruční: sudo tailscale up --login-server <homelab.headscaleUrl>
    extraSetFlags = [
      "--advertise-exit-node"
      "--advertise-routes=${config.homelab.lanSubnet}"
    ];
  };

  networking.firewall = {
    trustedInterfaces = [ "tailscale0" ];
    allowedUDPPorts = [ 41641 ];
  };

  networking.nat = {
    enable = true;
    enableIPv6 = true;
    externalInterface = config.homelab.lanInterface;
    internalInterfaces = [ "tailscale0" ];
  };

  systemd.services.tailscale-udp-gro = {
    description = "Vypnuti UDP GRO pro maximalni rychlost Tailscale";
    after = [ "network.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.ethtool}/bin/ethtool -K ${config.homelab.lanInterface} rx-udp-gro-forwarding off rx-gro-list off";
    };
  };
}

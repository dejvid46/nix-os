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

  systemd.services.tailscale-udp-gro = let
    dev = "sys-subsystem-net-devices-${config.homelab.lanInterface}.device";
  in {
    description = "Vypnuti UDP GRO pro maximalni rychlost Tailscale";
    # Ovladač ethernetu (genet) je v mainline kernelu modul -> čekat na zařízení, ne na network.target
    bindsTo = [ dev ];
    after = [ dev ];
    wantedBy = [ dev ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.ethtool}/bin/ethtool -K ${config.homelab.lanInterface} rx-udp-gro-forwarding off rx-gro-list off";
    };
  };
}

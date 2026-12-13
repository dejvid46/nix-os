{
  config,
  pkgs,
  lib,
  inputs,
  ...
}: let
  hostname = "pi";
  user = "dejvid";

  timeZone = "Europe/Prague";
  defaultLocale = "en_US.UTF-8";

  mySecretList = [
    "userPassword"
  ];
in {

  imports = [
    ./hardware-configuration.nix

    ../../modules/homelab/options.nix
    ../../modules/homelab/storage.nix
    ../../modules/homelab/proxy.nix

    ../../modules/nixos/ssl/step-ca.nix
    ../../modules/nixos/adguard.nix
    ../../modules/nixos/tailscale.nix
    ../../modules/nixos/docker.nix
    ../../modules/nixos/opencloud.nix
    ../../modules/nixos/ai-stack.nix
    ../../modules/nixos/editor.nix
  ];

  # ---- Hodnoty pro tuto instalaci -------------------------------------------
  homelab = {
    domain = "dejvid.pi";
    lanIp = "192.168.88.35";
    lanSubnet = "192.168.88.0/24";
    lanInterface = "end0";
    adminUser = user;
    headscaleUrl = "https://185.223.31.38.nip.io";
    adminSshKeys = [
      "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQC4qN7mVKIQvzV5RGJoQArSaGQqCFUALMMZk6kep6l7Dq9jy9ifGrerCcnxMZCTd54myGIFs7J4zQIPi/9xMGEGZB73h288yAYP4UbGUHl5AeUn37YJG67h4nTXDhLh9QZAeUwbc1noOgrO/WjaP7HaRLdMLyE3HyVtvew/264i0gua5Vx9Hr+b3t4IYyRVe7olh993hQrO9jNHQO4ZORmC2v3perM4Qyh0faxFcq3QFDUqV2S+EtXyEGus4leD+J4yHu9LeMsr0/wJPAPrNrjJ0iKqYH+t+s3arRSLab64SSr3Ji7IRo7lysKFQ93sWP8Nt2WQAq5muIF5d3c9G2SaiWzlqxzYmR1Omug2ClSpdg2ZkasIh/m70IX9ckxrs/HhIWBrIvOX4GSVTRAZc3cHjftJekCWMvtFEey6oSYE4J+TlpRydeUpHD3eP0gleCYVIPwdVl0NTlPsynfkxzs+DC90vftr7y60SY54Jhx3TaE+35+Y8adt3fQ1Hanl/Lc= daviddvorak@Davids-MacBook-Air.local"
    ];
  };
  # ---------------------------------------------------------------------------

  networking.hostName = hostname;

  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  environment.systemPackages = with pkgs; [
    tcpdump
    btrfs-progs
    htop
    iftop
    lm_sensors
    tcptrack
    tmux
    git

    (pkgs.callPackage ../../scripts/wol.nix {})
    inputs.agenix.packages.${pkgs.stdenv.hostPlatform.system}.default
  ];

  # homelab.key = jeden age klíč pro "produkt" (password manager, NIKDY do gitu).
  age.identityPaths = [
    "/var/lib/agenix/homelab.key"
  ];

  age.secrets = lib.genAttrs mySecretList (name: {
    file = ../../secrets/${name}.age;
  });

  services.openssh.enable = true;

  networking.firewall = {
    enable = true;
    # CRITICAL: Docker Swarm overlay networks (vxlan) often fail on NixOS
    # due to strict reverse path filtering. This allows the traffic to flow.
    checkReversePath = false;
  };

  networking.nameservers = [ "1.1.1.1" "8.8.8.8" ];

  time.timeZone = timeZone;

  i18n = {
    defaultLocale = defaultLocale;
    extraLocaleSettings = {
      LC_ADDRESS = defaultLocale;
      LC_IDENTIFICATION = defaultLocale;
      LC_MEASUREMENT = defaultLocale;
      LC_MONETARY = defaultLocale;
      LC_NAME = defaultLocale;
      LC_NUMERIC = defaultLocale;
      LC_PAPER = defaultLocale;
      LC_TELEPHONE = defaultLocale;
      LC_TIME = defaultLocale;
    };
  };

  zramSwap = {
    enable = true;
    memoryPercent = 50;
  };

  services.journald.settings.Journal = {
    SystemMaxUse = "500M";
    MaxRetentionSec = "1month";
  };

  users = {
    mutableUsers = false;
    users."${user}" = {
      isNormalUser = true;
      hashedPasswordFile = config.age.secrets.userPassword.path;
      extraGroups = [ "wheel" ];
      # Pojistka: přihlášení klíčem funguje, i kdyby agenix nedešifroval heslo
      openssh.authorizedKeys.keys = config.homelab.adminSshKeys;
    };
  };

  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 15d";
  };

  # Mainline LTS kernel z binary cache (rpi kernel z nixos-hardware se kompiluje lokálně, hodiny)
  boot.kernelPackages = pkgs.linuxPackages;

  system.stateVersion = "23.11";
}

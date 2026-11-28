# Home-lab v2: „SaaS“ repo + OpenCloud (runbook, 2026-11-22)

> Nahrazuje `claude/upgrade-runbook-2026-11.md`. Nextcloud končí, takže odpadá celý upgrade řetězec 31→35.

## Architektura v jedné větě

**Repo = produkt, OS disk = jednorázový, `/mnt/nas` (btrfs RAID1) = jediné, co se chrání.**

| Vrstva | Kde | Při reinstalaci |
|---|---|---|
| OS, balíčky, konfigurace | git repo → SD karta | `nixos-rebuild switch` → identické |
| Soubory (fotky…) | `/mnt/nas` = subvolume `files`, RAID1 | ✅ zůstávají, OpenCloud je při startu znovu načte |
| Snapshoty | subvolume `snapshots` (btrbk, hodinové) | ✅ zůstávají |
| CA (root + intermediate) | repo (crt veřejně, klíč přes agenix) | ✅ stejná CA → Mac/telefon nic neřeší |
| step-ca DB, ACME účty, certy | `/var/lib/step-ca`, `/var/lib/acme` (SD) | ♻️ prázdné → aplikace si certy vyžádají znovu |
| OpenCloud účty, sdílení, náhledy | `/var/lib/opencloud` (SD) | ♻️ znovu vytvořit uživatele |
| Tailscale, AdGuard logy, 9router/headroom | SD | ♻️ `tailscale up`, zbytek se neřeší |
| **`homelab.key`** (age klíč pro secrets) | password manager | 🔑 jediná věc, kterou při instalaci nahráváš ručně |

Postgres, Redis, PHP a Nextcloud zmizí úplně. OpenCloud je jedna Go binárka bez DB a se storage driverem `posix` ukládá soubory na disk **jako normální soubory se stejnou strukturou, jakou vidíš na webu**. Fotky tak přečteš i bez OpenCloudu.

### Cílová struktura repa

```
flake.nix
hosts/pi/configuration.nix           # jen hodnoty: doména, IP, uživatel, SSH klíče
hosts/pi/hardware-configuration.nix  # jen root FS + kernel moduly
modules/homelab/options.nix          # „API“ produktu: homelab.*
modules/homelab/storage.nix          # btrfs RAID1, snapshoty, scrub
modules/homelab/proxy.nix            # homelab.apps.<x> → nginx vhost + step-ca cert
modules/nixos/ssl/step-ca.nix        # CA (90denní certy)
modules/nixos/adguard.nix            # DNS, wildcard *.domain → Pi
modules/nixos/tailscale.nix          # exit node + subnet router deklarativně
modules/nixos/opencloud.nix
modules/nixos/ai-stack.nix
modules/nixos/docker.nix
secrets/…
```

Přidat novou aplikaci = jeden řádek `homelab.apps.<jméno> = { port = …; };` → automaticky vznikne `https://<jméno>.dejvid.pi` s certifikátem a DNS záznamem.

---

## Fáze 1 – Ověření disků (Pi, starý systém)

```bash
sudo btrfs filesystem show                 # musí ukázat 2 zařízení (devid 1, devid 2)
sudo btrfs filesystem df /mnt/nas/data     # Data, RAID1 + Metadata, RAID1 (ne "single"/"DUP")
sudo btrfs device stats /mnt/nas/data      # všechny čítače chyb 0
sudo btrfs filesystem usage /mnt/nas/data  # volné místo (fotky z Nextcloudu ~8 GB se sem musí vejít)
```

**Pokud není RAID1** (druhý disk nepřipojený do FS nebo profil `single`):
```bash
sudo btrfs device add /dev/sdX /mnt/nas/data              # jen pokud druhý disk ještě není ve FS – SMAŽE ho
sudo btrfs balance start -dconvert=raid1 -mconvert=raid1 /mnt/nas/data   # trvá hodiny
```

**Label** – produkt počítá s FS označeným `nas`, nezávisle na `/dev/sda`/`sdb`:
```bash
sudo btrfs filesystem label /mnt/nas/data nas
ls -l /dev/disk/by-label/nas               # ověření
```

Napájení: dva disky přímo z USB Pi 4 (budget 1,2 A) = riziko náhodného odpojení. `dmesg | grep -iE 'usb.*(reset|disconnect)|btrfs.*error'` musí být prázdné; jinak napájený hub.

## Fáze 2 – Nové subvolumes + export z Nextcloudu (starý systém)

Nová struktura na stejném FS (nic se nemaže, starý subvolume `data` zůstává):
```bash
sudo mkdir -p /mnt/.nas-root
sudo mount -o subvolid=5 /dev/disk/by-label/nas /mnt/.nas-root
sudo btrfs subvolume create /mnt/.nas-root/files
sudo btrfs subvolume create /mnt/.nas-root/snapshots
sudo btrfs subvolume list /mnt/.nas-root     # data, files, snapshots
```

Export souborů z Nextcloudu (datadir je na SD, soubory v něm jsou už normální soubory):
```bash
sudo nextcloud-occ maintenance:mode --on
sudo ls /var/lib/nextcloud/data              # najdi jméno NC uživatele (ne appdata_*, ne files_external)
NCUSER=admin                                 # ← uprav
sudo mkdir -p /mnt/.nas-root/data/import
sudo rsync -aH --info=progress2 /var/lib/nextcloud/data/$NCUSER/files/ /mnt/.nas-root/data/import/$NCUSER/
```
`-a` zachová `mtime` (důležité pro řazení fotek podle data). Další soubory, které chceš v cloudu (např. dříve sdílené přes Sambu v `/mnt/nas/data`), přesuň také do `import/`.

Používal jsi v Nextcloudu **kalendář/kontakty**? Exportuj je teď z webu (Calendar → ⋯ → Export, Contacts → Export) – OpenCloud je neumí, náhrada je Radicale (lze doplnit později jako `homelab.apps.dav`).

Pojistka pro návrat k Nextcloudu (stačí jednou):
```bash
sudo -u postgres pg_dumpall | sudo tee /mnt/.nas-root/data/import/nextcloud-pg-$(date +%F).sql >/dev/null
sudo btrfs subvolume snapshot -r /mnt/.nas-root/data /mnt/.nas-root/snapshots/data-pre-v2
sudo nextcloud-occ maintenance:mode --off
```

**Ověření:**
```bash
sudo find /var/lib/nextcloud/data/$NCUSER/files -type f | wc -l
sudo find /mnt/.nas-root/data/import/$NCUSER -type f | wc -l      # stejné číslo
sudo du -sh /var/lib/nextcloud/data/$NCUSER/files /mnt/.nas-root/data/import/$NCUSER
```

## Fáze 3 – Refactor repa (Mac, branch)

```bash
cd ~/Desktop/code/nix-os && git checkout -b homelab-v2
git rm modules/nixos/nextcloud.nix modules/nixos/nginx.nix modules/nixos/pihole.nix \
       modules/nixos/baserow.nix modules/nixos/samba.nix
echo "homelab.key" >> .gitignore
```

### `flake.nix`
Jen `nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";` (zůstává) a později `nix flake update`. Po vydání **nixos-26.11** (konec listopadu 2026) doporučuji přepnout na stabilní větev a aktualizovat pravidelně.

### `modules/homelab/options.nix`
```nix
{ lib, ... }:
let inherit (lib) mkOption types; in {
  options.homelab = {
    domain       = mkOption { type = types.str; description = "Interní doména, aplikace běží na <app>.<domain>."; };
    lanIp        = mkOption { type = types.str; description = "IP Pi v LAN (DHCP rezervace v routeru)."; };
    lanSubnet    = mkOption { type = types.str; };
    lanInterface = mkOption { type = types.str; default = "end0"; };
    adminUser    = mkOption { type = types.str; };
    adminSshKeys = mkOption { type = types.listOf types.str; default = [ ]; };
    headscaleUrl = mkOption { type = types.str; };

    nas = {
      label          = mkOption { type = types.str; default = "nas"; };
      mountPoint     = mkOption { type = types.str; default = "/mnt/nas"; };
      rootMountPoint = mkOption { type = types.str; default = "/mnt/.nas-root"; };
    };

    apps = mkOption {
      default = { };
      description = "Aplikace publikované přes nginx na https://<name>.<domain>.";
      type = types.attrsOf (types.submodule {
        options = {
          port        = mkOption { type = types.port; };
          websockets  = mkOption { type = types.bool; default = false; };
          extraConfig = mkOption { type = types.lines; default = ""; };
        };
      });
    };
  };
}
```

### `modules/homelab/storage.nix`
```nix
{ config, ... }:
let
  nas    = config.homelab.nas;
  device = "/dev/disk/by-label/${nas.label}";
  opts   = [ "noatime" "compress=zstd:1" "nofail" "x-systemd.device-timeout=30s" ];
in {
  boot.supportedFilesystems = [ "btrfs" ];

  # Jediný pracovní adresář pro soubory = subvolume "files"
  fileSystems.${nas.mountPoint} = {
    inherit device; fsType = "btrfs";
    options = [ "subvol=files" ] ++ opts;
  };

  # Top-level FS pro správu (snapshoty, scrub). Nic sem nezapisuj ručně.
  fileSystems.${nas.rootMountPoint} = {
    inherit device; fsType = "btrfs";
    options = [ "subvolid=5" ] ++ opts;
  };

  # Bit-rot: scrub najde a z druhé kopie RAID1 opraví poškozená data
  services.btrfs.autoScrub = {
    enable = true;
    interval = "monthly";
    fileSystems = [ nas.rootMountPoint ];
  };

  # Ochrana proti smazání/přepsání (RAID1 ochrání jen proti smrti disku)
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
```
`nofail` = Pi nabootuje i bez disků (SSH funguje), služby s `RequiresMountsFor` ale nenastartují a nezačnou zapisovat na SD. Při výpadku jednoho disku se RAID1 **nepřipojí** (chybí `degraded`) – záměrně: raději stojící cloud než tichý provoz bez redundance. Ruční nouzový mount: `mount -o degraded,subvol=files /dev/sdX /mnt/nas`.

### `modules/homelab/proxy.nix`
```nix
{ config, lib, pkgs, ... }:
let
  h    = config.homelab;
  fqdn = name: "${name}.${h.domain}";
in {
  services.nginx = {
    enable = true;
    recommendedProxySettings = true;
    recommendedTlsSettings = true;
    recommendedOptimisation = true;
    recommendedGzipSettings = true;

    virtualHosts = lib.mapAttrs' (name: app: lib.nameValuePair (fqdn name) {
      forceSSL = true;
      enableACME = true;          # → step-ca (security.acme.defaults.server)
      locations."/" = {
        proxyPass = "http://127.0.0.1:${toString app.port}";
        proxyWebsockets = app.websockets;
        extraConfig = app.extraConfig;
      };
    }) h.apps;
  };

  # step-ca ověřuje HTTP-01 challenge → doména musí na Pi vést na sebe sama
  networking.hosts."127.0.0.1" = map fqdn (lib.attrNames h.apps);

  # Při prvním bootu: objednávka certu až když step-ca odpovídá
  systemd.services = lib.mapAttrs' (name: _: lib.nameValuePair "acme-order-renew-${fqdn name}" {
    wants = [ "step-ca.service" ];
    after = [ "step-ca.service" ];
    preStart = ''
      ${pkgs.curl}/bin/curl -fsS --retry 30 --retry-delay 2 --retry-all-errors \
        https://127.0.0.1:9000/health > /dev/null
    '';
  }) h.apps;

  networking.firewall.allowedTCPPorts = [ 80 443 ];
}
```

### `modules/nixos/ssl/step-ca.nix` – jediná změna: ACME provisioner s 90denními certy
```nix
      authority = baseConfig.authority // {
        provisioners = baseConfig.authority.provisioners ++ [
          {
            type = "ACME";
            name = "acme";
            claims = {
              defaultTLSCertDuration = "2160h";   # 90 dní
              maxTLSCertDuration = "2160h";
            };
          }
        ];
      };
```
**Proč:** step-ca vydává ve výchozím stavu certy na **24 h**. NixOS kontroluje obnovu 1× denně s náhodným posunem až 24 h → cert může vypršet dřív, než se obnoví (občasné HTTPS chyby „z ničeho nic“). S 90 dny se obnovuje ve třetině zbývající platnosti (~60. den) a denní kontrola má obrovskou rezervu.

CA identita zůstává v repu (`certs/*.crt` + šifrovaný intermediate klíč), takže **po reinstalaci je to stejná CA** a klienti (Mac, telefon) nic neřeší. Badger DB jen eviduje vydané certy – prázdná DB po reinstalaci je v pořádku, nginx si certy vyžádá znovu. (Pozor jen na kombinaci *smazaná step-ca DB + zachovaný `/var/lib/acme`* → „account does not exist“. Řešení: `sudo rm -rf /var/lib/acme/*` a restart `acme-*`.)

### `modules/nixos/adguard.nix` – změny
```nix
{ config, ... }:
let h = config.homelab; in {
  services.adguardhome = {
    enable = true;
    host = "127.0.0.1";        # web UI jen přes nginx
    port = 8081;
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
        safe_search.enabled = false;
        # jeden wildcard pro všechny aplikace – nová app nepotřebuje DNS změnu
        rewrites = [
          { domain = "*.${h.domain}"; answer = h.lanIp; enabled = true; }
          { domain = h.domain;        answer = h.lanIp; enabled = true; }
        ];
      };
      filters = [ /* beze změny */ ];
    };
  };

  homelab.apps.adguard = { port = 8081; };

  networking.firewall.allowedTCPPorts = [ 53 ];
  networking.firewall.allowedUDPPorts = [ 53 ];
}
```
`rewrites` patří v aktuálním schématu AdGuard Home pod `filtering`, ne pod `dns`.

### `modules/nixos/opencloud.nix` (nový)
```nix
{ config, pkgs, ... }:
let
  h    = config.homelab;
  root = h.nas.mountPoint;
in {
  age.secrets.opencloudEnv.file = ../../secrets/opencloudEnv.age;   # IDM_ADMIN_PASSWORD=…

  services.opencloud = {
    enable = true;
    url = "https://cloud.${h.domain}";
    address = "127.0.0.1";
    port = 9200;
    environmentFile = config.age.secrets.opencloudEnv.path;
    environment = {
      OC_INSECURE = "true";
      PROXY_TLS = "false";                           # TLS terminuje nginx
      OC_LOG_LEVEL = "warn";

      # Soubory = normální soubory na RAID1, složka podle jména uživatele
      STORAGE_USERS_DRIVER = "posix";
      STORAGE_USERS_ID_CACHE_STORE = "nats-js-kv";
      STORAGE_USERS_POSIX_ROOT = root;
      STORAGE_USERS_POSIX_PERSONAL_SPACE_PATH_TEMPLATE = "users/{{.User.Username}}";
      STORAGE_USERS_POSIX_WATCH_FS = "true";         # změny zvenku (scp, Samba) hned vidět
    };
  };

  systemd.services.opencloud = {
    unitConfig.RequiresMountsFor = [ root ];         # bez NAS nenastartuje
    serviceConfig = {
      ReadWritePaths = [ root ];                     # modul má ProtectSystem=strict
      ExecStartPre = "+${pkgs.coreutils}/bin/chown opencloud:opencloud ${root}";
    };
  };

  boot.kernel.sysctl."fs.inotify.max_user_watches" = 524288;   # WATCH_FS na velkém stromu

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
```
Proč `users/{{.User.Username}}` místo výchozího `users/<UUID>`: po reinstalaci dostane nový účet nové UUID, ale stejné jméno → OpenCloud najde svoji starou složku a při startu ji načte (`STORAGE_USERS_POSIX_SCAN_FS` je ve výchozím stavu zapnuté). Sdílení a odkazy se ztratí, soubory ne.

### `modules/nixos/ai-stack.nix` – doplnit
```nix
    headroom = { …; pull = "newer"; };
    "9router" = { …; pull = "newer"; };
  };   # konec oci-containers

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
```
(`Host`, `X-Real-IP`, `X-Forwarded-For`, `proxy_http_version 1.1` a `Connection ""` už dodá `recommendedProxySettings`.)

### `modules/nixos/tailscale.nix` – doplnit deklarativní routy
```nix
  services.tailscale = {
    enable = true;
    useRoutingFeatures = "server";
    extraSetFlags = [
      "--advertise-exit-node"
      "--advertise-routes=${config.homelab.lanSubnet}"
    ];
  };
```
Zbytek (NAT, UDP GRO service) beze změny. Ruční `boot.kernel.sysctl` forwarding můžeš smazat – nastaví ho `useRoutingFeatures`. Registrace zůstává ruční (1 příkaz, viz instalace).

### `hosts/pi/hardware-configuration.nix`
Smaž oba bloky `fileSystems."/mnt/nas/…"` (přesunuto do `storage.nix`). Root FS s UUID `44444444-…` nech – je to standardní UUID oficiálního NixOS SD image, takže sedí na každou čerstvou instalaci.

### `hosts/pi/configuration.nix` – změny
```nix
  mySecretList = [ "userPassword" ];        # piholePassword pryč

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
  ];

  homelab = {
    domain       = "dejvid.pi";
    lanIp        = "192.168.88.35";
    lanSubnet    = "192.168.88.0/24";
    adminUser    = user;
    headscaleUrl = "https://185.223.31.38.nip.io";
    adminSshKeys = [ "ssh-ed25519 AAAA… mac" ];      # ← tvůj veřejný klíč z Macu
  };

  # Pojistka: SSH klíčem se dostaneš dovnitř, i kdyby agenix nedešifroval heslo
  users.users.${user}.openssh.authorizedKeys.keys = config.homelab.adminSshKeys;

  age.identityPaths = [
    "/var/lib/agenix/homelab.key"            # produkt: jeden klíč pro všechna zařízení
    "/etc/ssh/ssh_host_ed25519_key"          # přechodně, smaž po Fázi 8
  ];

  environment.systemPackages = with pkgs; [
    …
    inputs.agenix.packages.${pkgs.stdenv.hostPlatform.system}.default   # pkgs.system je deprecated
  ];

  networking.firewall = {
    enable = true;
    checkReversePath = false;
    # 445/139/137/138 (Samba) a 5201 (iperf) pryč
  };
```

## Fáze 4 – Secrets (Mac)

1. **Deploy klíč** – jeden klíč pro „produkt“, nezávislý na hardwaru:
   ```bash
   nix shell nixpkgs#age -c age-keygen -o homelab.key    # vypíše "Public key: age1…"
   ```
   Obsah `homelab.key` ulož do password manageru. Do gitu **nikdy** (je v `.gitignore`).

2. `secrets/secrets.nix`:
   ```nix
   let
     desktop = "ssh-ed25519 AAAAC3…sUQd dejvi@DESKTOP-RN8MS24";
     homelab = "age1…";                                          # z kroku 1
     pi      = "ssh-ed25519 AAAAC3…08vV root@nixos";             # přechodně
     all = [ desktop homelab pi ];
   in {
     "userPassword.age".publicKeys = all;
     "stepcaPassword.age".publicKeys = all;
     "stepcaIntermediatePassword.age".publicKeys = all;
     "aiStackEnv.age".publicKeys = all;
     "opencloudEnv.age".publicKeys = all;
   }
   ```
3. Admin heslo OpenCloudu + přešifrování (z počítače, kde je privátní klíč `desktop`):
   ```bash
   cd secrets
   nix run github:ryantm/agenix -- -e opencloudEnv.age -i ~/.ssh/id_ed25519
   #   obsah: IDM_ADMIN_PASSWORD=<silné heslo>
   nix run github:ryantm/agenix -- -r -i ~/.ssh/id_ed25519
   git rm piholePassword.age baserowPassword.age nextcloudPassword.age
   ```
4. Klíč na Pi:
   ```bash
   scp homelab.key dejvid@192.168.88.35:/tmp/
   ssh dejvid@192.168.88.35 'sudo install -D -m 400 -o root -g root /tmp/homelab.key /var/lib/agenix/homelab.key && rm /tmp/homelab.key'
   ```

**Ověření:** `nix run github:ryantm/agenix -- -d opencloudEnv.age -i homelab.key` vypíše heslo (= nový klíč umí dešifrovat).

## Fáze 5 – Přepnutí (Pi)

```bash
git commit -am "homelab v2: opencloud, homelab.apps, storage" && git push   # Mac
# Pi:
cd ~/nix-os && git fetch && git checkout homelab-v2
nix flake update
nixos-rebuild build --flake .#pi             # build bez aktivace – eval chyby uvidíš tady
```
Eval chyby oprav podle hlášky (NixOS u přejmenovaných options píše novou cestu). Pokud dojde místo na SD: smaž `/var/lib/nextcloud/data/$NCUSER/files` – kopie je na RAID1 + snapshot z Fáze 2.

Mění se mounty (`/mnt/nas/data` → `/mnt/nas`), proto **boot, ne switch**:
```bash
sudo umount /mnt/.nas-root                   # dočasný mount z Fáze 2
sudo nixos-rebuild boot --flake .#pi && sudo reboot
```

**Ověření (po rebootu):**
```bash
systemctl --failed                                    # prázdné
findmnt /mnt/nas /mnt/.nas-root                       # oba btrfs z /dev/disk/by-label/nas
systemctl status step-ca opencloud nginx adguardhome
systemctl list-units 'acme-*' --all                   # order-renew = exited/success
for a in cloud adguard ai; do
  echo | openssl s_client -connect 127.0.0.1:443 -servername $a.dejvid.pi 2>/dev/null \
    | openssl x509 -noout -subject -issuer -enddate
done                                                  # issuer = tvoje Step CA, enddate ≈ +90 dní
dig @192.168.88.35 cokoliv.dejvid.pi +short           # 192.168.88.35 (wildcard)
ss -tlnp | grep -E ':(9200|8081|20128|9000) '         # vše na 127.0.0.1
journalctl -u opencloud -n 50 --no-pager
free -h                                               # bez Nextcloud/Postgres/PHP výrazně víc volné RAM
```
Na Macu: `https://cloud.dejvid.pi` → přihlášení `admin` + heslo z `opencloudEnv`, certifikát důvěryhodný bez varování.

## Fáze 6 – Import fotek do OpenCloudu

1. Web → Admin → Users → vytvoř uživatele (např. `david`). Přihlas se jím jednou → vznikne `/mnt/nas/users/david`.
   ```bash
   ls -la /mnt/nas/users/                # složka "david", vlastník opencloud
   ```
2. Import (reflink = kopie v rámci btrfs bez zabrání místa, okamžitě):
   ```bash
   sudo systemctl stop opencloud
   # oba cesty přes stejný mount (/mnt/.nas-root) → reflink vždy projde
   sudo cp -a --reflink=always /mnt/.nas-root/data/import/$NCUSER/. /mnt/.nas-root/files/users/david/
   sudo chown -R opencloud:opencloud /mnt/nas/users/david
   sudo systemctl start opencloud
   journalctl -u opencloud -f            # startovní scan zpracovává nové soubory
   ```
3. **Ověření:** na webu vidíš složky a fotky s původními daty, náhledy se generují; `sudo find /mnt/nas/users/david -type f | wc -l` = číslo z Fáze 2.
4. Klienti: OpenCloud Desktop (Mac) a OpenCloud mobilní aplikace – server `https://cloud.dejvid.pi`. Telefon musí mít nainstalovanou a důvěryhodnou root CA (stejně jako dosud).

## Fáze 7 – VPS (nezávislé, kdykoliv)

```bash
cd /home/docker/headscale
# compose: headscale/headscale:0.29.7, caddy:2  (pin místo :latest)
docker compose pull && docker compose up -d
cd /home/docker/rustdesk && docker compose pull && docker compose up -d
docker image prune -f
apt update && apt full-upgrade -y
```
Po prvním `tailscale set` z Pi (nový `extraSetFlags`) zkontroluj schválení rout:
```bash
docker exec headscale headscale nodes list-routes
docker exec headscale headscale nodes approve-routes -i <ID-pi> -r "0.0.0.0/0,::/0,192.168.88.0/24"
```
**Ověření:** `headscale version` = 0.29.7, z telefonu přes mobilní data funguje exit node i `https://cloud.dejvid.pi`.

## Fáze 8 – Úklid (po 2–4 týdnech bez problémů)

```bash
sudo btrfs subvolume delete /mnt/.nas-root/data           # starý subvolume (Postgres, NC temp, import)
sudo btrfs subvolume delete /mnt/.nas-root/snapshots/data-pre-v2
sudo rm -rf /var/lib/nextcloud /var/lib/redis-nextcloud
```
V repu: z `secrets.nix` odstraň `pi` host key, `agenix -r`, z `age.identityPaths` odeber `/etc/ssh/ssh_host_ed25519_key`. Tím je repo úplně nezávislé na konkrétním kusu hardwaru.

---

## Instalace na nové zařízení (onboarding „produktu“)

Předpoklady: Raspberry Pi 4, SD karta, dva disky s btrfs RAID1 a labelem `nas` (subvolumes `files`, `snapshots`), `homelab.key`.

**Nové prázdné disky** (jednorázově, SMAŽE je):
```bash
sudo mkfs.btrfs -L nas -d raid1 -m raid1 /dev/sdX /dev/sdY
sudo mount /dev/disk/by-label/nas /mnt && sudo btrfs subvolume create /mnt/files \
  && sudo btrfs subvolume create /mnt/snapshots && sudo umount /mnt
```

**Instalace:**
1. Nahraj oficiální NixOS aarch64 SD image na kartu, nabootuj, nastav heslo uživatele `nixos` (`passwd`), zjisti IP.
2. Nahraj `homelab.key` do `/var/lib/agenix/homelab.key` (mode 400, root).
3. ```bash
   nix-shell -p git --run 'git clone <repo> ~/nix-os'
   sudo env NIX_CONFIG='experimental-features = nix-command flakes' nixos-rebuild boot --flake ~/nix-os#pi
   sudo reboot
   ```
4. Tailscale: `sudo tailscale up --login-server https://185.223.31.38.nip.io` → na VPS `headscale nodes register …` + `approve-routes` (Fáze 7).
5. OpenCloud: přihlas se jako `admin`, vytvoř uživatele se **stejnými jmény** jako dřív → po prvním přihlášení najdou své soubory.

Hotovo: HTTPS pro všechny `homelab.apps` naběhne samo (step-ca + nginx), DNS přes wildcard v AdGuardu, klienti důvěřují stejné CA.

**DR test (doporučeno 1× ročně):** proveď instalaci na náhradní SD kartu, původní kartu odlož. Když vše běží do 30 minut, je produkt reprodukovatelný; když ne, víš přesně, co v repu chybí. Původní karta = okamžitý rollback.

## Rollback

- **Fáze 5 selže:** při bootu vyber předchozí generaci (nebo `sudo nixos-rebuild switch --rollback`) → Nextcloud stack se vrátí, `/mnt/nas/data` je netknutý.
- **Soubory:** `sudo btrfs subvolume list /mnt/.nas-root` → obnov ze `snapshots/files.<datum>` (např. `cp -a --reflink=always`).
- **Návrat k Nextcloudu:** `snapshots/data-pre-v2` + `nextcloud-pg-*.sql` z Fáze 2.

## Co tahle architektura vědomě neřeší

**RAID1 + snapshoty nejsou záloha.** Chrání proti smrti jednoho disku a smazání souboru, ne proti požáru, přepětí, krádeži nebo chybě btrfs. Pro fotky doporučuji off-site kopii: `services.restic.backups` šifrovaně na Hetzner Storage Box / Backblaze B2 (~1 TB za pár EUR měsíčně), nebo `btrbk` send na třetí disk mimo byt. Na VPS (25 GB) se nevejde.

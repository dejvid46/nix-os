# Upgrade home-labu na nejnovější verze (runbook, 2026-11-22)

## Zjištěný stav

| Komponenta | Teď | Cíl | Riziko |
|---|---|---|---|
| `nixpkgs` (flake.lock) | nixos-unstable z **2025-12-28** (~11 měsíců staré) | nixos-unstable (aktuální) | střední – přeskakuješ celý release 26.05 |
| `nixos-hardware`, `agenix` | 2025-12 / 2025-11 | aktuální | nízké (nový RPi kernel → reboot) |
| Nextcloud | `pkgs.nextcloud31` (EOL, v aktuálním nixpkgs už **neexistuje**) | `nextcloud35` | **vysoké** – Nextcloud umí upgrade jen o **1 major**: 31→32→33→34→35 |
| PostgreSQL | 15 (vybráno přes `system.stateVersion = "23.11"`) | zůstává 15 | nízké – major upgrade DB je samostatný úkol (PG15 EOL 11/2027) |
| Docker na Pi (headroom, 9router) | `:latest`, `pull = "missing"` (default) | nové image | nízké – rebuild NixOS **sám nic nestáhne** |
| Headscale (VPS) | 0.29.4 | 0.29.7 | nízké – patch release |
| Caddy, RustDesk (VPS) | `:latest` | aktuální | nízké |

**Proč přes nixos-26.05:** aktuální `nixos-unstable` obsahuje jen `nextcloud33`–`35` (`nextcloud32` odstraněn 2026-09-19), ale tvůj Nextcloud je na 31. Větev `nixos-26.05` má `nextcloud32`–`35`, takže na ní projdeš celý řetězec 32→33→34→35 a teprve pak přepneš na unstable. NixOS modul Nextcloudu skok přes víc majorů sám odmítne (`nextcloud-setup` selže), ale nespoléhej na to.

**Pořadí:** záloha → VPS (control plane první, nové Tailscale klienty potřebují aktuální Headscale) → Pi na 26.05 + Nextcloud řetězec → Pi na unstable → Docker image na Pi → závěrečné ověření.

---

## Krok 0 – Příprava repa (Mac)

```bash
cd ~/Desktop/code/nix-os
git status                       # čistý strom
git checkout -b upgrade-2026-11
```

## Krok 0b – Místo na SD kartě (Pi)

Stav 2026-11-22: `/` = 29 GB, volno 5.1 GB (82 %). První rebuild stáhne skoro celou novou closure systému a stará generace musí zůstat kvůli rollbacku → 5 GB je na hraně. Cíl: ≥ 8–10 GB volno.

```bash
nix path-info -Sh /run/current-system          # velikost aktuální closure ≈ kolik zabere nová
sudo du -xh -d1 / 2>/dev/null | sort -h | tail
sudo du -sh /var/lib/docker /var/lib/nextcloud /nix/store
sudo nix-env -p /nix/var/nix/profiles/system --list-generations
sudo nix-collect-garbage --delete-older-than 3d # nechá aktuální + poslední generace
sudo nix-store --optimise                       # hardlink deduplikace store
docker system df && docker image prune -a -f    # nepoužívané image (běžící zůstanou)
df -h /
```

Pokud je hodně v `/var/lib/docker` nebo `/var/lib/nextcloud/data`, patří na NAS (např. `virtualisation.docker.daemon.settings.data-root = "/mnt/nas/data/docker";`) – samostatná změna, ne během upgradu.

## Krok 1 – Záloha (Pi)

Upgrade Nextcloudu migruje DB **jednosměrně** – `nixos-rebuild --rollback` vrátí binárky, ale ne schéma DB. Bez dumpu není rollback.

Pozor: `/mnt/nas` samo **není mount** (leží na SD kartě). NAS disk je připojený jen jako `/mnt/nas/data` (subvol `data`). Všechny zálohy proto patří pod `/mnt/nas/data/…`.

```bash
findmnt /mnt/nas/data                             # musí ukázat /dev/sda[/data] btrfs – jinak STOP
df -h / /mnt/nas/data                             # na / (SD karta) chci min. ~8 GB volno
sudo nextcloud-occ maintenance:mode --on
sudo mkdir -p /mnt/nas/data/backup /mnt/nas/data/.snapshots
sudo -u postgres pg_dumpall | sudo tee /mnt/nas/data/backup/pg-$(date +%F).sql > /dev/null
sudo tar czf /mnt/nas/data/backup/nc-config-$(date +%F).tar.gz /var/lib/nextcloud/config
# read-only snapshot subvolume "data" (nested snapshot se do dalších snapshotů nepropisuje):
sudo btrfs subvolume snapshot -r /mnt/nas/data /mnt/nas/data/.snapshots/data-pre-upgrade-$(date +%F)
sudo nextcloud-occ maintenance:mode --off
sudo nextcloud-occ status                         # poznač si versionstring (31.0.x)
```

**Ověření:** `ls -lh /mnt/nas/data/backup/` – SQL dump má rozumnou velikost (ne 0 B), `head` ukazuje `-- PostgreSQL database cluster dump`; `sudo btrfs subvolume list /mnt/nas/data` ukazuje snapshot.

Datadir (`/var/lib/nextcloud/data`) není na NAS – pokud tam máš hodně dat, zálohuj ho také (`rsync -a` na NAS).

## Krok 2 – VPS: Headscale, Caddy, RustDesk, OS

Před tím záloha Headscale (viz `claude/vps-migrace-lxc-kvm.md`, Krok 2 – stačí `db.sqlite` + `noise_private.key`).

V `/home/docker/headscale/docker-compose.yml` **pinni verze** místo `latest`:

```yaml
  headscale:
    image: headscale/headscale:0.29.7
  caddy:
    image: caddy:2
```

```bash
cd /home/docker/headscale
docker compose pull && docker compose up -d
cd /home/docker/rustdesk && docker compose pull && docker compose up -d
docker image prune -f                 # 25 GB disk – staré image pryč
apt update && apt full-upgrade -y
[ -f /var/run/reboot-required ] && reboot     # jen na KVM; v LXC kernel patří hostiteli
```

**Ověření:**
```bash
docker exec headscale headscale version            # 0.29.7
docker logs headscale --tail 50                    # žádné migration/noise chyby
docker exec headscale headscale nodes list         # Pi online
docker exec headscale headscale nodes list-routes  # exit node + 192.168.88.0/24 schválené
docker logs caddy --tail 30                        # cert načten z /data
df -h /
```

## Krok 3 – Pi: přechod na nixos-26.05 + Nextcloud 32

`flake.nix`:
```nix
nixpkgs.url = "github:nixos/nixpkgs/nixos-26.05";
```

`modules/nixos/nextcloud.nix`:
```nix
package = pkgs.nextcloud32;
```

`modules/nixos/nextcloud.nix` – zafixuj PostgreSQL explicitně (zmizí warning a nic tě nepřekvapí při změně `stateVersion`):
```nix
services.postgresql = {
  enable = true;
  package = pkgs.postgresql_15;
};
```

`hosts/pi/configuration.nix` – `pkgs.system` je deprecated:
```nix
inputs.agenix.packages.${pkgs.stdenv.hostPlatform.system}.default
```

```bash
nix flake update                       # aktualizuje nixpkgs, nixos-hardware, agenix
git commit -am "upgrade: nixos-26.05, nextcloud32"
```

Na Pi (v repu, po `git pull`):
```bash
nixos-rebuild build --flake .#pi                      # nejdřív jen build, nic se nemění
nix store diff-closures /run/current-system ./result | grep -E 'nextcloud|linux|tailscale|docker|adguard|postgres'
sudo nixos-rebuild switch --flake .#pi
```

Při eval chybě typu „option renamed/removed“ ji uprav podle hlášky – NixOS hlášky přímo říkají novou cestu. Build je na Pi pomalejší, většina jde z binary cache (aarch64).

**Ověření (po každém Nextcloud kroku stejné):**
```bash
systemctl status nextcloud-setup.service phpfpm-nextcloud.service nginx.service
journalctl -u nextcloud-setup -n 50 --no-pager
sudo nextcloud-occ status                    # versionstring 32.x, needsDbUpgrade: false
sudo nextcloud-occ app:update --all
sudo nextcloud-occ app:list --disabled       # appky, které nová verze vypnula kvůli nekompatibilitě
sudo nextcloud-occ db:add-missing-indices
```
+ web `https://nextcloud.dejvid.pi` → Administration → Overview bez kritických varování.

## Krok 4 – Nextcloud 33 → 34 → 35 (stále na 26.05)

Pro každou verzi zvlášť: změň `package = pkgs.nextcloud33;` → `git commit` → `sudo nixos-rebuild switch --flake .#pi` → ověření z Kroku 3. Pak totéž pro `nextcloud34` a `nextcloud35`. **Nikdy nepřeskakuj verzi.**

Po dokončení na 35 restartuj Pi (nový RPi kernel z `nixos-hardware`):
```bash
sudo reboot
uname -r; systemctl --failed
```

## Krok 5 – Pi: přechod na nixos-unstable

`flake.nix`:
```nix
nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
```
```bash
nix flake update
nixos-rebuild build --flake .#pi && sudo nixos-rebuild switch --flake .#pi
```
Nextcloud zůstává `nextcloud35`, takže tady už jde jen o zbytek systému.

> Alternativa pro server: zůstat na `nixos-26.05` (resp. `nixos-26.11` po vydání). Stabilní větev dostává bezpečnostní backporty a méně breaking changes – na produkční NAS je to rozumnější volba než unstable.

**Ověření:**
```bash
systemctl --failed
tailscale status && tailscale netcheck
journalctl -u tailscaled -n 30 --no-pager
systemctl status tailscale-udp-gro.service             # oneshot proběhl (exit 0)
ethtool -k end0 | grep -E 'rx-udp-gro-forwarding|rx-gro-list'   # off
dig @192.168.88.35 nextcloud.dejvid.pi +short          # AdGuard odpovídá, 192.168.88.35
systemctl status step-ca adguardhome
```

## Krok 6 – Docker image na Pi (headroom, 9router)

`oci-containers` má default `pull = "missing"` → s `:latest` se image po stažení už **nikdy neaktualizuje**. V `modules/nixos/ai-stack.nix` přidej k oběma kontejnerům:
```nix
pull = "newer";      # při startu služby stáhne image, pokud je v registry novější
```
Pak:
```bash
sudo nixos-rebuild switch --flake .#pi
sudo systemctl restart docker-headroom docker-9router
docker images --digests | grep -E 'headroom|9router'
docker image prune -f
```
Dlouhodobě lepší: pinnout konkrétní tag/digest a zvedat ho vědomě v gitu (reprodukovatelnost + rollback).

**Ověření:**
```bash
systemctl status docker-headroom docker-9router
docker logs 9router --tail 30
curl -sk https://ai.dejvid.pi -o /dev/null -w '%{http_code}\n'
```

## Krok 7 – Úklid a merge

```bash
git checkout main && git merge upgrade-2026-11
sudo nix-collect-garbage --delete-older-than 7d   # až po pár dnech bez problémů – maže rollback generace
```
Klienti mimo homelab (telefon, PC): aktualizuj Tailscale aplikace ručně.

## Rollback

- **Systém bez Nextcloudu:** `sudo nixos-rebuild switch --rollback`, nebo při bootu vyber starší generaci.
- **Nextcloud po DB migraci:** nestačí rollback generace. Postup: `maintenance:mode --on` → `systemctl stop phpfpm-nextcloud nextcloud-setup` → obnov DB z `pg-YYYY-MM-DD.sql` (`sudo -u postgres psql -f …` do prázdného clusteru) → obnov `config/` a data snapshot → přepni na generaci s předchozí verzí Nextcloudu.
- **Headscale:** vrať image tag na `0.29.4` + zálohovaný `db.sqlite`.
- **Docker na Pi:** `docker tag <starý-digest> …:latest` nebo pin na digest z `docker images --digests` před upgradem.

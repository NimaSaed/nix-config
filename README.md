# nix-config

Nix flake for my homelab and personal machines.

## Hosts

| Host       | Role                              | Platform                               |
| ---------- | --------------------------------- | -------------------------------------- |
| `chestnut` | Server: ZFS, Samba, pods, HAOS VM | NixOS                                  |
| `walnut`   | VPS, WireGuard relay for chestnut | NixOS                                  |
| `hazelnut` | LattePanda desktop                | NixOS                                  |
| `mac`      | Personal Mac                      | nix-darwin                             |
| `peanut`   | Work laptop                       | Ubuntu + home-manager + system-manager |

## Layout

```
hosts/<host>/     system config; shared parts in hosts/common/{core,optional}
home/nima/        home-manager; <host>.nix per host, shared parts in common/{core,optional}
modules/          podman pods, HAOS VM
pkgs/ overlays/   custom packages
iso/              installer image
scripts/          install and update helpers
```

## Podman module

```mermaid
flowchart LR
    internet([Internet]) -->|80 / 443| walnut["walnut (VPS)"]
    walnut -->|WireGuard| traefik

    subgraph chestnut
        traefik[Traefik]
        auth["auth<br/>Authelia, LLDAP"]
        haos[HAOS VM]

        subgraph pods
            direction TB
            media ~~~ nextcloud ~~~ immich ~~~ paperless
            ai ~~~ vaultwarden ~~~ tools
        end

        traefik -.->|forward auth| auth
        traefik --> pods
        traefik --> haos
    end
```

chestnut is behind NAT, so walnut is its public endpoint: it forwards ports 80/443 over WireGuard and keeps the home IP hidden.

| Pod             | Services                                   |
| --------------- | ------------------------------------------ |
| `reverse-proxy` | Traefik                                    |
| `auth`          | Authelia, LLDAP                            |
| `media`         | Jellyfin, Sonarr, Radarr, NZBGet, Seerr    |
| `nextcloud`     | Nextcloud, Collabora, Talk, Whiteboard     |
| `immich`        | Immich                                     |
| `paperless`     | Paperless-ngx, paperless-ai, paperless-gpt |
| `ai`            | LiteLLM, Open WebUI                        |
| `vaultwarden`   | Vaultwarden                                |
| `tools`         | Homepage, IT-Tools, changedetection.io     |

- **Runtime:** rootless Podman under user `poddy`, declared with quadlet-nix. No Podman socket.
- **Pods:** one `modules/podman/pod-<name>.nix` each, enabled with `services.pods.<name>.enable`. `reverse-proxy` and `auth` are always on.
- **Routing:** containers set `routes = mkTraefikRoute { ... }`. Routes are built into a Traefik file-provider config and served at `<subdomain>.<domain>`.
- **Secrets:** sops-nix templates, mounted as env files.
- **Updates:** images auto-update nightly and unused ones are pruned daily.

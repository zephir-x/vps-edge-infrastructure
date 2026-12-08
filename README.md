<div align="center">

# Production Multi-Project VPS Edge Infrastructure
### Self-Hosted PaaS Architecture | Zero-Touch Pull CD | Encrypted Disaster Recovery

[![Ubuntu](https://img.shields.io/badge/Host-Ubuntu_26.04_LTS-E95420?style=for-the-badge&logo=ubuntu&logoColor=white)](https://ubuntu.com/)
[![Docker](https://img.shields.io/badge/Orchestration-Docker_Compose-2496ED?style=for-the-badge&logo=docker&logoColor=white)](https://docs.docker.com/compose/)
[![Nginx](https://img.shields.io/badge/Edge_Gateway-Nginx_Alpine-009639?style=for-the-badge&logo=nginx&logoColor=white)](https://nginx.org/)
[![Cloudflare](https://img.shields.io/badge/CDN_%26_R2-Cloudflare_IPv6_%7C_R2-F38020?style=for-the-badge&logo=cloudflare&logoColor=white)](https://www.cloudflare.com/)
[![GHCR](https://img.shields.io/badge/Registry-GHCR.io-181717?style=for-the-badge&logo=github&logoColor=white)](https://github.com/features/packages)
[![Watchtower](https://img.shields.io/badge/Pull_CD-Watchtower-406170?style=for-the-badge&logo=docker&logoColor=white)](https://github.com/nickfedor/watchtower)
[![.NET 9](https://img.shields.io/badge/Workloads-.NET_9_%7C_PHP_8-512BD4?style=for-the-badge&logo=dotnet&logoColor=white)](https://dotnet.microsoft.com/)

<p align="center">
  An engineering case study and infrastructure blueprint demonstrating how to operate <strong>14 production containers</strong> (4 full-stack web platforms, 3 PostgreSQL instances, 1 SQLite engine, a custom L4 TCP game relay daemon, and an opt-in Watchtower Pull CD agent) within a strict <strong>9.8 GB disk quota</strong>, complete with automated weekly base-image patching and <strong>AES-256 encrypted Cloudflare R2 backups</strong>.
</p>

[Live Portfolio](https://kacpergumulak.pl) • [System Architecture](#2-high-level-network--traffic-architecture) • [Pull CD & Patching](#5-zero-build-pull-cd--patch-management) • [Security Post-Mortem](#7-security-hardening--incident-post-mortem) • [Disaster Recovery](#8-encrypted-off-site-backups--disaster-recovery)

</div>

---

## Table of Contents
1. [Executive Summary & Engineering Context](#1-executive-summary--engineering-context)
2. [High-Level Network & Traffic Architecture](#2-high-level-network--traffic-architecture)
3. [Hosted Production Systems & Ecosystem](#3-hosted-production-systems--ecosystem)
4. [Evolution of Container Network Isolation](#4-evolution-of-container-network-isolation)
5. [Zero-Build Pull CD & Patch Management](#5-zero-build-pull-cd--patch-management)
6. [Low-Footprint Resource Tuning (.NET, PostgreSQL & Watchtower)](#6-low-footprint-resource-tuning-net-postgresql--watchtower)
7. [Security Hardening & Incident Post-Mortem](#7-security-hardening--incident-post-mortem)
8. [Encrypted Off-Site Backups & Disaster Recovery](#8-encrypted-off-site-backups--disaster-recovery)
9. [Custom L4 TCP Game Relay Architecture](#9-custom-l4-tcp-game-relay-architecture)
10. [Repository Structure & Operational Workflows](#10-repository-structure--operational-workflows)

---

## 1. Executive Summary & Engineering Context

Deploying multiple full-stack applications to managed cloud services (e.g., Azure App Services, AWS ECS) quickly scales into significant monthly costs. Conversely, hosting numerous independent systems on a budget-friendly Virtual Private Server (Mikrus VPS) introduces strict hardware, operational, and networking constraints:
- **Storage Ceiling:** A hard `9.8 GB` root filesystem limit (`/dev/mapper/pve-vm`, maintained at `~3.8 GB` / `42%` utilization with `0B` reclaimable image space), leaving zero room for local SDKs, compiler caches, or dangling Docker layers.
- **Network Topology (IPv4 CGNAT vs. Routable IPv6):** The VPS operates behind a shared IPv4 NAT with only two dedicated high-range TCP/UDP ports (`20xxx`, `30xxx`), while exposing a dedicated, publicly routable `/128` IPv6 address.
- **Multi-Runtime Density & Operational Overhead:** Running concurrent `.NET 9` APIs, `PHP-FPM` workers, `React` SPAs, and multiple `PostgreSQL 16/17` engines without triggering the Linux OOM killer, while eliminating repetitive manual SSH deployments and ensuring rapid recovery in case of host failure.

This repository serves as a sanitized architectural blueprint documenting the production routing rules, memory optimizations, Pull CD automation, security mitigations, and bare-metal Disaster Recovery runbook engineered to solve these constraints.

![Production VPS Terminal Status](assets/terminal-health.png)

---

## 2. High-Level Network & Traffic Architecture

The infrastructure splits incoming traffic into two distinct OSI pathways and separates runtime automation from the public data plane:
1. **Layer 7 (HTTP/HTTPS & WebSockets):** Public domains use Cloudflare DNS configured with `AAAA` records pointing directly to the server's public IPv6 address (`2a01:4f9:3a:xxxx::117`). Cloudflare acts as an IPv4-to-IPv6 gateway, DDoS shield, and SSL terminator (Flexible SSL), forwarding clean HTTP requests over IPv6 Port `80` to the central `nginx-proxy` container.
2. **Layer 4 (Raw TCP Socket Stream):** Real-time multiplayer game traffic bypasses HTTP proxies entirely, connecting directly via the VPS provider's IPv4 NAT port forwarding (`20xxx/tcp`) to a containerized `.NET` TCP relay daemon.
3. **Control & Recovery Plane (Outbound-Only):** `watchtower` polls GHCR and Docker Hub over outbound HTTPS every 15 minutes, while a daily host `cron` job streams AES-256 encrypted snapshots outbound to a private Cloudflare R2 bucket. Zero inbound ports or GitHub SSH keys are exposed for deployment or backups.

```mermaid
flowchart TB
    subgraph Clients["External Clients & Players"]
        WebUser["Web Browser (IPv4 / IPv6)<br/>HTTPS :443 / WSS"]
        GamePlayers["Billiards Game Clients<br/>Host & Peer (Raw TCP)"]
        StaticUser["Portfolio Visitor<br/>kacpergumulak.pl"]
    end

    subgraph Edge["Cloudflare Edge & External Registries"]
        CFPages["Cloudflare Pages CDN<br/>Static Vanilla JS/CSS"]
        CFProxy["Cloudflare Reverse Proxy<br/>WAF, SSL Termination, IPv4-to-IPv6"]
        GHCR["GHCR & Docker Hub<br/>Pre-built Container Images"]
        CFR2[("Cloudflare R2 (Private)<br/>mikrus-backups<br/>daily/ 14d + latest.tar.gz.gpg")]
    end

    subgraph VPS["Mikrus VPS Host (Ubuntu 26.04 LTS | UFW Hardened)"]
        direction TB
        UFW{{"UFW Host Firewall<br/>Allow: 80/tcp, 20xxx/tcp, SSH"}}

        subgraph Ops["Automation & DR Plane (No Exposed Ports)"]
            Watchtower["watchtower (nickfedor/watchtower)<br/>Opt-In Pull CD (900s) + Image Prune"]
            BackupCron["Host Cron (04:30 UTC)<br/>pg_dump + SQLite + Volumes + AES-256 GPG"]
        end

        subgraph L4_Isolated["L4 Direct NAT Mapping"]
            Billiards["billiards_relay (.NET Daemon)<br/>Host :20xxx -> Container :7777"]
        end

        subgraph Docker_WebProxy["External Docker Network: web-proxy"]
            NginxGateway["nginx-proxy (nginx:alpine)<br/>Central L7 Router & Dotfile Blocker<br/>Docker DNS Resolver: 127.0.0.11"]
        end

        subgraph App1["Stack 1: GymCore (gymcore.com.pl)"]
            GC_FE["gymcore_frontend (Nginx/React)"]
            GC_API["gymcore_api (.NET 9)"]
            GC_DB[("gymcore_postgres<br/>PG 16 - No Auto-Update")]
        end

        subgraph App2["Stack 2: GameNest (gamenest.com.pl)"]
            GN_NX["game-store-nginx-1"]
            GN_PHP["game-store-php-1 (PHP-FPM)"]
            GN_DB[("game-store-db-1<br/>PG 16 - No Auto-Update")]
        end

        subgraph App3["Stack 3: ProjectHub (myprojecthub.com.pl)"]
            PH_FE["projecthub_web (Nginx/React)"]
            PH_API["projecthub_api (.NET 9 + SignalR)"]
            PH_DB[("projecthub_postgres<br/>PG 17 Tuned - No Auto-Update")]
        end

        subgraph App4["Stack 4: Kraków360 (kraków360.pl)"]
            CR_FE["cracow360_web (Nginx/React)"]
            CR_API["cracow360_api (.NET 9)"]
            CR_DB[("SQLite + JSON<br/>Bind Mount")]
        end
    end

    StaticUser -->|HTTPS| CFPages
    WebUser -->|HTTPS / WSS| CFProxy
    CFProxy -->|HTTP over IPv6 :80<br/>AAAA Record| UFW
    GamePlayers -->|Raw TCP Stream<br/>IPv4 NAT :20xxx| UFW

    UFW -->|:20xxx/tcp| Billiards
    UFW -->|:80/tcp| NginxGateway

    Watchtower -.->|"Poll Digests (15m)"| GHCR
    BackupCron -->|"rclone AES-256 Upload"| CFR2

    NginxGateway -->|"/ (UI)"| GC_FE
    NginxGateway -->|"/api/*"| GC_API
    GC_API --> GC_DB

    NginxGateway -->|"/ (Max 100MB)"| GN_NX
    GN_NX -->|FastCGI :9000| GN_PHP
    GN_PHP --> GN_DB

    NginxGateway -->|"/ & /kanbanHub (WS)"| PH_FE
    PH_FE -->|Internal Proxy :8080| PH_API
    PH_API --> PH_DB

    NginxGateway -->|"/ (Punycode IDN)"| CR_FE
    CR_FE -->|Internal Proxy :8080| CR_API
    CR_API --> CR_DB
```

![Cloudflare IPv6 DNS Setup](assets/cloudflare-dns-ipv6.png)

---

## 3. Hosted Production Systems & Ecosystem

All domain-backed services are routed through the VPS gateway, except for the personal portfolio site which is deliberately offloaded to **Cloudflare Pages** to reserve VPS capacity for stateful workloads.

| System | Public Domain / Endpoint | Tech Stack | Architectural Highlights |
| :--- | :--- | :--- | :--- |
| **Kraków360** | [kraków360.pl](https://kraków360.pl)<br/>*(`xn--krakw360-y3a.pl`)* | `.NET 9 Minimal API`, `React`, `Leaflet`, `SQLite`, `DeepSeek AI` | Internationalized Domain Name (IDN Punycode) routing; strictly isolated backend container; read-only JSON contract bind mounts. |
| **ProjectHub** | [myprojecthub.com.pl](https://myprojecthub.com.pl) | `.NET 9`, `React`, `TypeScript`, `SignalR`, `PostgreSQL 17` | Full-duplex WebSocket connection upgrade (`/kanbanHub`) with 3600s keep-alive timeouts; custom PostgreSQL buffer tuning; healthcheck-gated startup. |
| **GymCore** | [gymcore.com.pl](https://gymcore.com.pl) | `.NET 9`, `CQRS`, `React`, `Stripe API`, `DeepSeek AI`, `PostgreSQL 16` | Path-based L7 split routing (`/` to SPA container, `/api/` directly to Kestrel backend); webhook signature verification. |
| **GameNest** | [gamenest.com.pl](https://gamenest.com.pl) | `Custom PHP MVC`, `PHP-FPM`, `Nginx`, `PostgreSQL 16` | Shared Docker volume (`gamenest_uploads`) mounted across Nginx and PHP-FPM containers; custom `100MB` body size limit for game archive uploads. |
| **Billiards Relay** | `<vps-host>:20xxx/tcp` | `.NET 9 Socket Daemon` | Custom Layer 4 TCP packet relay solving NAT traversal for P2P multiplayer sessions via dynamic room codes. |
| **Watchtower Agent** | *(Internal Docker Socket)* | `nickfedor/watchtower` (`Go`) | Opt-in Pull CD daemon polling GHCR and Docker Hub every 900s, performing rolling restarts and automatic dangling image cleanup. |
| **Developer Portfolio** | [kacpergumulak.pl](https://kacpergumulak.pl)<br/>*([GitHub Repo](https://github.com/zephir-x/portfolio-site))* | `Vanilla JS`, `HTML5`, `CSS3 Glassmorphism`, `JSON i18n` | Hosted externally on **Cloudflare Pages** (Edge CDN) as a zero-dependency SPA, decoupling static branding from VPS uptime. |

---

## 4. Evolution of Container Network Isolation

A closer inspection of `gateway/nginx.conf` and the `apps/*/docker-compose.yml` files reveals two distinct networking patterns. Rather than refactoring legacy stacks blindly, the infrastructure documents a deliberate architectural evolution across project generations:

```mermaid
flowchart LR
    subgraph Gen1["Generation 1 Topology (e.g., GymCore)"]
        direction TB
        G1_Proxy["nginx-proxy"]
        G1_FE["gymcore_frontend"]
        G1_API["gymcore_api"]
        G1_DB[("gymcore_postgres")]

        G1_Proxy -.->|"web-proxy net (/)"| G1_FE
        G1_Proxy -.->|"web-proxy net (/api/)"| G1_API
        G1_API ===>|"gymcore_internal net"| G1_DB
    end

    subgraph Gen2["Generation 2 Topology (ProjectHub & Kraków360)"]
        direction TB
        G2_Proxy["nginx-proxy"]
        G2_FE["projecthub_web<br/>(Internal Nginx Proxy)"]
        G2_API["projecthub_api<br/>(Air-Gapped from Gateway)"]
        G2_DB[("projecthub_postgres")]

        G2_Proxy -.->|"web-proxy net (All Traffic)"| G2_FE
        G2_FE ===>|"projecthub_internal net"| G2_API
        G2_API ===>|"projecthub_internal net"| G2_DB
    end
```

### Generation 1: Shared Gateway Network (`GymCore`)
In the earliest deployment, both `gymcore_frontend` and `gymcore_api` were attached to the external `web-proxy` network. The central `nginx-proxy` performed path-based routing (`location /api/` vs `location /`).
- **Drawback:** Attaching the backend API container directly to the shared `web-proxy` bridge meant that any other compromised container on `web-proxy` could potentially probe `gymcore_api:8080` laterally.

### Generation 2: Double Reverse Proxy & Strict Backend Air-Gapping (`ProjectHub` & `Kraków360`)
In newer systems, **only the frontend Nginx container** (`projecthub_web`, `cracow360_web`) is attached to the shared `web-proxy` network. The `.NET 9` backend APIs and databases reside exclusively inside isolated project bridges (`projecthub_internal`, `cracow360_internal`).
- **Benefit:** The backend API is completely invisible to the main gateway and other hosted projects. The frontend container serves static React files and proxies `/api` or `/kanbanHub` requests internally across the private bridge.

### Dynamic DNS Resolution in Nginx (`127.0.0.11`)
By default, Nginx resolves upstream hostnames only once during startup. If a single application container is down for maintenance when `nginx-proxy` boots, Nginx fails with `host not found in upstream` and crashes all 4 domains.

To prevent cascading outages, every location block utilizes Docker's embedded DNS server (`127.0.0.11`) paired with runtime variable evaluation:

```nginx
resolver 127.0.0.11 valid=30s;
set $upstream_cracow_web http://cracow360_web:80;
proxy_pass $upstream_cracow_web;
```

This forces Nginx to start regardless of upstream availability and re-resolve container IPs dynamically every 30 seconds.

---

## 5. Zero-Build Pull CD & Patch Management

Compiling `.NET 9` solutions or running `npm run build` directly on a budget VPS spikes CPU load to 100%, exhausts RAM, and leaves behind gigabytes of NuGet/npm caches. To maintain a clean `~3.8 GB / 9.8 GB` disk footprint without storing SSH keys in GitHub Secrets, the infrastructure combines **Zero-Build CI**, **Pull-based CD (Watchtower)**, and **Zero-Spam Patch Management**.

```mermaid
sequenceDiagram
    autonumber
    actor Dev as Developer / Sunday CRON
    participant GH as GitHub Repositories (x5)
    participant GHA as GitHub Actions Runner
    participant GHCR as GitHub Container Registry
    participant WT as Watchtower (VPS Pull CD)
    participant Docker as Mikrus Docker Engine

    Dev->>GH: git push origin main OR Scheduled Rebuild (Sun 03:00-04:00 UTC)
    GH->>GHA: Trigger CI/CD Pipeline
    par Validation & Compilation
        GHA->>GHA: Buildx with isolated GHA cache scopes (no-cache on schedule)
    and
        GHA->>GHA: Pull latest rolling base layers (nginx:1-alpine, node:22, php:8.3, .NET 9)
    end
    GHA->>GHCR: Push updated images (:latest)
    Note over WT,Docker: Zero SSH keys in GitHub Secrets & zero source code on VPS
    loop Every 900s (15 min)
        WT->>GHCR: Compare remote manifest digests for 11 opt-in containers
    end
    WT->>GHCR: Pull changed layers only
    WT->>Docker: Rolling restart (SIGTERM/SIGQUIT -> recreate with identical config)
    WT->>Docker: WATCHTOWER_CLEANUP=true (Remove superseded image immediately)
    Note over Docker: Disk Reclaimable stays 0B (Databases untouched)
```

![Zero-Build Deployment Workflow](assets/deploy-workflow.png)

### Key Architectural Decisions

- **Pull CD (`nickfedor/watchtower:latest`) over Push SSH:**
  - Uses the actively maintained `nickfedor/watchtower` fork compatible with modern Docker Engine APIs (Docker 29.10.0 / API v1.57), replacing the unmaintained `containrrr/watchtower`.
  - **Strict Opt-In Isolation (`WATCHTOWER_LABEL_ENABLE=true`):** Only 11 explicitly labeled containers (`com.centurylinklabs.watchtower.enable=true`) are managed. All 3 PostgreSQL containers (`game-store-db-1`, `gymcore_postgres`, `projecthub_postgres`) are intentionally excluded to eliminate any risk of unplanned database restarts or major-version data volume corruption.
  - **900s Poll Interval & Auto-Pruning:** Polling every 15 minutes avoids `429 Too Many Requests` rate limits on Docker Hub (shared IPv4 CGNAT) while `WATCHTOWER_CLEANUP=true` immediately deletes superseded layers, keeping `docker system df` Reclaimable at `0B`.
  - **Silent Operation & Zero Credentials:** Runs without noisy webhook notifications and without mounting `/root/.docker/config.json` (all GHCR images are public), minimizing credential exposure on the host.
- **Staggered Weekly Base-Image Rebuilds (OS & Runtime Layer):**
  - Application Dockerfiles use rolling tags (`nginx:1-alpine`, `node:22-alpine`, `php:8.3-fpm-alpine`, `mcr.microsoft.com/dotnet/aspnet:9.0`) instead of pinned patch versions.
  - All 5 repositories execute a Sunday `schedule` rebuild staggered in 15-minute intervals (`03:00` Kraków360, `03:15` ProjectHub, `03:30` GymCore, `03:45` GameNest, `04:00` Billiards Relay UTC) with `pull: true` and `no-cache: true`, automatically baking upstream Alpine, OpenSSL, Nginx, PHP, and `.NET` runtime patches into fresh GHCR images without staggering all container restarts simultaneously.
- **Zero-Spam CVE Monitoring (Application Layer):**
  - Instead of maintaining noisy weekly `.github/dependabot.yml` version-bump PRs across 5 solo repositories, each repository enables **GitHub Dependabot Alerts** (weekly digest, no auto-opened PRs). Application dependencies are patched selectively when real CVEs are reported, while PRs trigger build-only Docker validation without pushing to GHCR.

---

## 6. Low-Footprint Resource Tuning (.NET, PostgreSQL & Watchtower)

Running 14 containers simultaneously requires overriding default enterprise configurations in `.NET` and `PostgreSQL`, which otherwise assume dedicated multi-core hardware.

### 1. Disabling .NET Server Garbage Collection (`DOTNET_gcServer=0`)
By default, ASP.NET Core inside a container enables **Server GC**, allocating independent managed heaps per logical CPU core and aggressively reserving memory before collecting. Setting `DOTNET_gcServer=0` switches to **Workstation GC**, keeping `.NET 9` API memory usage stably between **45 MB and 90 MB** under load.

### 2. PostgreSQL 17 Shared Buffer & Connection Capping
Standard PostgreSQL images allocate `128 MB+` for `shared_buffers` and allow `100` concurrent connections. In `apps/projecthub/docker-compose.yml`, the engine is tuned explicitly at startup:

```yaml
command: postgres -c shared_buffers=64MB -c work_mem=4MB -c max_connections=30
```

### 3. Hard Cgroup Memory Ceilings

| Service Role | Assigned Memory Ceiling | Runtime Optimization Applied |
| :--- | :---: | :--- |
| **PostgreSQL 17 (`projecthub_postgres`)** | `192 MB` | Custom `shared_buffers=64MB`, `work_mem=4MB`, Alpine base |
| **.NET 9 Backend APIs (`projecthub_api`, `cracow360_api`)** | `192 MB - 256 MB` | `DOTNET_gcServer=0` (Workstation GC), Release publish |
| **Watchtower Agent (`watchtower`)** | `96 MB` | Go binary (`~20 MB` idle, `96 MB` burst ceiling for self-update), log cap `2x5MB` |
| **Nginx SPA Frontends (`projecthub_web`, `cracow360_web`)** | `64 MB` | Lightweight `nginx:1-alpine` serving pre-bundled static assets |
| **L4 TCP Relay Daemon (`billiards_relay`)** | `64 MB` (`0.50 CPU`) | Raw socket multiplexing, `DOTNET_gcServer=0`, log cap `3x10MB` |

---

## 7. Security Hardening & Incident Post-Mortem

Production engineering is defined by how systems evolve after failure. During an earlier iteration of this infrastructure, a security incident occurred on one of the hosted projects. Below is the transparent post-mortem and the defense-in-depth architecture implemented in response.

### Incident Post-Mortem: Environment & Token Exposure
- **Root Cause:** An early configuration of the PHP-based application (`GameNest`) suffered from a path-resolution misconfiguration before central gateway rules were standardized. Automated vulnerability scanners exploited this to read environment variables (`.env`), exposing database credentials and a GitHub Personal Access Token (PAT) stored on the host.
- **Immediate Remediation:**
  1. Revoked and rotated all GitHub tokens, GHCR credentials, and application secrets immediately.
  2. Audited running processes, crontab entries, and `/root/.ssh/authorized_keys` to rule out persistent backdoors.
  3. Rebuilt container volumes with fresh database passwords.

### Defense-in-Depth Mitigations Implemented

1. **Global Dotfile Blocking at the L7 Gateway (`gateway/nginx.conf`):**
   Every virtual host on the central `nginx-proxy` rejects requests targeting hidden files or directories (`.env`, `.git`, `.htaccess`) before packets reach any application container:
   ```nginx
   server_tokens off;
   location ~ /\. {
       deny all;
   }
   ```
2. **Elimination of Host-Bound Database Ports (Docker vs. UFW Bypass Prevention):**
   Publishing ports via `ports: - "5432:5432"` in Docker Compose modifies `iptables` `PREROUTING` chains directly, bypassing `ufw`. In this infrastructure, **zero databases or internal APIs declare a `ports:` directive**. Only `nginx-proxy` (`80/tcp`) and `billiards_relay` (`20xxx/tcp`) bind to the host network interface.
3. **Least-Privilege Automation Credentials:**
   - Watchtower runs without any mounted GitHub PAT (`config.json` is omitted because all GHCR packages are public).
   - Cloudflare R2 backups use an API token scoped strictly to **Object Read & Write** on the single `mikrus-backups` bucket (Public Access: Disabled), with all archives encrypted client-side via AES-256 GPG before leaving the VPS.
4. **SSH Key-Only Authentication & UFW Baseline (`scripts/firewall-hardening.sh`):**
   `PasswordAuthentication no` in `/etc/ssh/sshd_config`, Ed25519/RSA key-only access over a non-standard NAT port, and default-deny UFW policy across IPv4 and IPv6.

---

## 8. Encrypted Off-Site Backups & Disaster Recovery

Rather than relying on `git clone` plus manual database dumps during an outage, the server produces self-contained, AES-256 encrypted snapshots (`~104 MiB` compressed) streamed directly to **Cloudflare R2** every day at `04:30 UTC` (`05:30 CET` / `06:30 CEST`, scheduled after Sunday CI rebuilds).

```mermaid
flowchart LR
    subgraph Host["Mikrus VPS (04:30 UTC Cron | flock)"]
        PG["3x PostgreSQL<br/>(pg_dump --clean)"]
        SQLite["Cracow360 SQLite<br/>(sqlite3 .backup)"]
        Vol["gamenest_uploads<br/>(tar --numeric-owner)"]
        Cfg["7x docker-compose.yml<br/>nginx.conf + 4x .env + scripts/"]
        GPG["Stream Pipe (/var/tmp):<br/>tar -czf - | gpg AES-256"]
    end

    subgraph R2["Cloudflare R2 (mikrus-backups | Private)"]
        Daily["daily/backup-YYYY-MM-DD_HHMM.tar.gz.gpg<br/>(14-day Object Lifecycle Expiration)"]
        Latest["latest.tar.gz.gpg<br/>(Persistent Pointer - Exempt from Lifecycle)"]
    end

    PG --> GPG
    SQLite --> GPG
    Vol --> GPG
    Cfg --> GPG
    GPG -->|"rclone v1.76+ (16M Multipart)<br/>timeout 20m + trap cleanup"| Daily
    Daily -->|"Server-Side Copy<br/>(0B VPS Egress)"| Latest
```

![Cloudflare R2 Encrypted Backups](assets/cloudflare-r2-backups.png)

### Snapshot Inventory (`scripts/backup-state.sh`)

| Component | Extraction Method | Why This Method |
| :--- | :--- | :--- |
| **PostgreSQL** (`gamenest_db`, `gymcore_db`, `projecthub_db`) | `docker exec ... pg_dump --clean --if-exists` | Logical online snapshots; never copies raw live Postgres data directories (which risks WAL corruption). |
| **Kraków360 SQLite & Contracts** | `sqlite3 ".timeout 5000" ".backup ..."` + `cp -a` | Transactionally consistent SQLite backup safe under concurrent reads/writes. |
| **GameNest Uploads** (`game-store_gamenest_uploads`) | `tar --numeric-owner` | Preserves exact `www-data` numeric UID/GID ownership across host reinstalls. |
| **Secrets & Stack State** | 4x `.env`, 7x `docker-compose.yml`, `nginx.conf`, `scripts/` | Eliminates configuration drift between GitHub and live production. |
| **RAM, Disk & Log Protection** | `/var/tmp` staging + `flock` + `trap cleanup EXIT` + `logrotate` | Keeps `~210 MiB` temporary dumps on disk instead of RAM-backed `/tmp` (`tmpfs`), blocks overlapping runs, cleans up unconditionally on exit, and rotates logs monthly (`su root root`, 3 rotations). |
| **Resilient R2 Transport** | `16M` S3 multipart + `timeout 20m` + server-side `latest` copy | Prevents `403 RequestTimeTooSkewed` on congested links, bounds stalled uploads, and updates `latest.tar.gz.gpg` inside R2 with zero duplicate egress. |

> [!IMPORTANT]
> **R2 Compatibility Note:** Ubuntu's default `apt` repository ships an outdated `rclone v1.60.1-DEV` that triggers `501 NotImplemented` errors against Cloudflare R2 during S3 object copy/finalization. Both production and `scripts/bootstrap-host.sh` install the official `.deb` package (`rclone v1.76+`) directly from `downloads.rclone.org` with `no_check_bucket = true` and no S3 ACL header.

### Bare-Metal Disaster Recovery Runbook (Fresh Ubuntu Host)

To rebuild the entire 14-container production host from scratch after a catastrophic failure, you only need two off-site secrets from your password manager: the **Cloudflare R2 API token** and the **AES-256 GPG passphrase** (`/root/.backup-pass`).

1. **Bootstrap the fresh OS layer** (Docker, official `rclone`, `gnupg`, `sqlite3`, `cron`, `logrotate`, `ufw`):
   ```bash
   git clone https://github.com/zephir-x/vps-edge-infrastructure.git /tmp/vps-infra
   chmod +x /tmp/vps-infra/scripts/*.sh
   /tmp/vps-infra/scripts/bootstrap-host.sh
   ```

2. **Configure off-site R2 credentials and decryption key:**
   ```bash
   mkdir -p /root/.config/rclone
   cat <<'EOF' > /root/.config/rclone/rclone.conf
   [r2]
   type = s3
   provider = Cloudflare
   access_key_id = <ACCESS_KEY_ID>
   secret_access_key = <SECRET_ACCESS_KEY>
   endpoint = https://<ACCOUNT_ID>.r2.cloudflarestorage.com
   no_check_bucket = true
   EOF
   chmod 600 /root/.config/rclone/rclone.conf

   # Save your off-site AES-256 passphrase
   printf '%s\n' '<YOUR_BACKUP_PASSPHRASE>' > /root/.backup-pass
   chmod 600 /root/.backup-pass
   ```

3. **Verify R2 connectivity and inspect available snapshots:**
   ```bash
   rclone ls r2:mikrus-backups
   ```

4. **Execute full automated recovery** (restores stacks, `.env`, volumes, starts Postgres first, imports SQL dumps, then starts all apps, gateway, and Watchtower):
   ```bash
   /tmp/vps-infra/scripts/restore-host.sh
   # Or restore a specific historical date:
   # /tmp/vps-infra/scripts/restore-host.sh daily/backup-YYYY-MM-DD_HHMM.tar.gz.gpg
   rm -rf /tmp/vps-infra
   ```

5. **Post-recovery verification:**
   ```bash
   docker ps --format "table {{.Names}}\t{{.Status}}"
   docker logs --tail 20 watchtower
   ```
   Confirm all 14 containers report `Up` and verify live HTTPS responses across all 4 domains.

---

## 9. Custom L4 TCP Game Relay Architecture

Home broadband connections and mobile networks place players behind Carrier-Grade NAT (CGNAT) and restrictive firewalls, making direct Peer-to-Peer (P2P) socket connections impossible without complex STUN/TURN hole-punching.

To power a custom multiplayer **Billiards Game**, the VPS hosts a lightweight `.NET` TCP Relay microservice (`apps/billiards-relay`):

```mermaid
sequenceDiagram
    autonumber
    participant Host as Player 1 (Game Host)
    participant Relay as Billiards TCP Relay (.NET Daemon)<br/>Mikrus VPS :20xxx -> :7777
    participant Peer as Player 2 (Joining Client)

    Host->>Relay: Connect TCP Socket & Request New Room
    Relay->>Relay: Allocate Virtual Room & Generate Session Code (e.g., #4829)
    Relay-->>Host: Return Room Code #4829 (Wait for Peer)
    Note over Host,Peer: Host shares code #4829 with Player 2
    Peer->>Relay: Connect TCP Socket & Send Code #4829
    Relay->>Relay: Bind Host Socket <-> Peer Socket Pair
    Relay-->>Host: Match Ready Signal
    Relay-->>Peer: Match Ready Signal
    loop Real-Time Physics & Cue Sync
        Host->>Relay: Raw TCP Byte Stream (Shot Vector / Ball State)
        Relay->>Peer: Forward Byte Stream (Zero Deserialization Overhead)
        Peer->>Relay: Raw TCP Byte Stream (Turn Response)
        Relay->>Host: Forward Byte Stream
    end
```

- **Zero Serialization Overhead:** Once two sockets are paired via a room code, the daemon acts as a bidirectional byte-stream pipe at Layer 4, forwarding packets in memory without parsing game-state JSON, resulting in minimal CPU footprint (`< 0.50 vCPU`) and sub-millisecond relay latency.

---

## 10. Repository Structure & Operational Workflows

> [!NOTE]
> **Blueprint vs. Host Path Mapping:** For readability, this repository organizes definitions logically into `gateway/` and `apps/<service>/`. On the live production VPS, all 7 stacks are deployed flatly under `/root/<stack>/` (`nginx-proxy`, `watchtower`, `game-store`, `gymcore`, `projecthub`, `cracow360`, `billiards-relay`), which is the layout expected and restored by `scripts/backup-state.sh` and `scripts/restore-host.sh`.

```text
vps-edge-infrastructure/
├── .github/
│   └── workflows/
│       └── ghcr-build-template.yml   # Reference Zero-Build CI template (Push + Sunday no-cache CRON)
├── apps/
│   ├── billiards-relay/
│   │   └── docker-compose.yml        # L4 TCP multiplayer game relay service (.NET 9)
│   ├── cracow360/
│   │   ├── data/
│   │   │   └── .gitkeep              # Directory structure for SQLite DB & read-only JSON contracts
│   │   ├── .env.example              # Sanitized environment variables template
│   │   └── docker-compose.yml        # Gen-2 isolated stack (SQLite + .NET 9 + React)
│   ├── game-store/
│   │   ├── .env.example
│   │   └── docker-compose.yml        # PHP-FPM + Nginx + PostgreSQL 16 with shared upload volume
│   ├── gymcore/
│   │   ├── .env.example
│   │   └── docker-compose.yml        # Gen-1 stack (.NET 9 + React + PG 16 + Stripe/DeepSeek)
│   ├── projecthub/
│   │   ├── .env.example
│   │   └── docker-compose.yml        # Gen-2 stack with SignalR WebSockets & tuned PG 17
│   └── watchtower/
│       └── docker-compose.yml        # Opt-in Pull CD daemon (nickfedor/watchtower, 900s, cleanup)
├── assets/                           # Architecture screenshots and terminal telemetry captures
├── gateway/
│   ├── docker-compose.yml            # Central nginx:alpine proxy container (Watchtower-managed)
│   └── nginx.conf                    # Virtual hosts, dynamic DNS resolver, WS upgrade, security rules
├── scripts/
│   ├── backup-state.sh               # Daily AES-256 GPG full-state backup pipeline to Cloudflare R2
│   ├── bootstrap-host.sh             # Fresh Ubuntu host setup (Docker, rclone .deb, cron, logrotate, UFW)
│   ├── deploy-service.sh             # Manual fallback for .env or docker-compose.yml config changes
│   ├── firewall-hardening.sh         # UFW ruleset initialization & SSH configuration check
│   └── restore-host.sh               # Automated bare-metal state recovery from Cloudflare R2
├── .gitignore                        # Blocks .env files, GPG passphrases, rclone.conf, SQL dumps & archives
└── README.md                         # Architecture documentation, security post-mortem & DR runbook
```

### Day-2 Operational Workflows

- **Code & Base-Image Updates (Automated):** Push to `main` (or wait for Sunday `03:00–04:00 UTC` scheduled rebuilds). GitHub Actions publishes new images to GHCR and Watchtower rolls them out within 15 minutes with automatic cleanup.
- **Configuration or Secret Updates (Manual):** Watchtower preserves the existing container runtime config and does not re-read `docker-compose.yml` or `.env`. After editing environment variables, volumes, or memory limits, recreate the affected stack manually via `docker compose up -d` (or `./scripts/deploy-service.sh`).
- **Backup Integrity Verification (On-Demand Stream Check):**
  ```bash
  rclone cat r2:mikrus-backups/latest.tar.gz.gpg \
    | gpg --decrypt --batch --pinentry-mode loopback --passphrase-file /root/.backup-pass \
    | tar -tzvf -
  ```

---

<div align="center">
  <sub>Designed, maintained, and documented by <strong>Kacper Gumulak</strong> • <a href="https://kacpergumulak.pl">kacpergumulak.pl</a></sub>
</div>
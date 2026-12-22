# Where each component's releases come from

Running versions come from `ops-versions`. "App" = where the software itself is released; "Chart" = Artifact Hub
name for `ops-upstream chart`. Artifact Hub's `latest` can be an rc/dev build — use the newest **stable** entry
from its `recent` list. Verified 2026-12-10.

| Component | Running (from ops-versions) | App upstream | Chart (Artifact Hub) | Notes |
|---|---|---|---|---|
| NVIDIA host driver (len) | node label `nvidia.com/cuda.driver-version.full` | WebFetch `https://www.nvidia.com/en-us/security/` (fixed versions per branch) | — | Not covered by unattended-upgrades. 🔴 when a bulletin lists a fixed version above the running one, or the running branch is no longer listed. Upgrade: `len-host/nvidia-driver/upgrade.sh`, needs a reboot. |
| k3s | `## k3s` line | `ops-upstream k3s` | — | Upgrade needs sudo on len (installer with INSTALL_K3S_VERSION). Bundled kube-system images follow k3s — skip them. |
| Envoy Gateway | `envoyproxy/gateway` image; chart `gateway-helm-…` | `gh envoyproxy/gateway` | `envoy-gateway/gateway-helm` | The `envoyproxy/envoy` proxy image is chosen by Envoy Gateway — don't report it separately. |
| cert-manager | `jetstack/cert-manager-controller` | `gh cert-manager/cert-manager` | `cert-manager/cert-manager` | |
| ECK operator | `eck/eck-operator` | `gh elastic/cloud-on-k8s` | `elastic/eck-operator` | See holds. |
| Elastic stack (ES, Kibana, Logstash, Filebeat — same version) | `elasticsearch` image | `gh elastic/elasticsearch` | `elastic/eck-stack` | One entry for all four. See holds. |
| kube-prometheus-stack | chart pinned in repo (see holds); operator image `prometheus-operator` | — | `prometheus-community/kube-prometheus-stack` | Major chart bumps are frequent and often just CRD/default changes — read the chart's UPGRADE notes on GitHub (`gh prometheus-community/helm-charts` is noisy; prefer WebFetch of artifacthub.io/packages/helm/prometheus-community/kube-prometheus-stack). Grafana/Prometheus/Alertmanager come with it: only report their **security** fixes. |
| GPU operator | `nvidia/gpu-operator` | `gh NVIDIA/gpu-operator` | `nvidia-gpu-operator/gpu-operator` | HOLD — see holds. |
| Frigate | `blakeblackshear/frigate` (`-tensorrt` variant) | `gh blakeblackshear/frigate` | (Artifact Hub copy is stale; chart pinned 7.8.0) | |
| Home Assistant | `home-assistant/home-assistant` | `gh home-assistant/core` | `helm-hass/home-assistant` | Monthly releases (YYYY.MM); a new month = 🟡 only if notes have breaking changes affecting used integrations, else ⚪. |
| Jenkins | `jenkins/jenkins:…-lts` | WebFetch `https://www.jenkins.io/changelog-stable/` | `jenkinsci/jenkins` | Security: WebFetch `https://www.jenkins.io/security/advisories/` — Jenkins advisories are 🔴 when core or an installed plugin is affected (anonymous read is ON here). |
| Keycloak | `keycloak/keycloak` | `gh keycloak/keycloak` | `codecentric/keycloakx` | Internet-facing login for everything → security fixes matter most. Ignore the old `nightly` prerelease. |
| Nextcloud | `nextcloud:…-apache` | `gh nextcloud/server` | `nextcloud/nextcloud` | Security advisories also at `gh`-style GHSA in release notes. |
| Open WebUI | `open-webui/open-webui` | `gh open-webui/open-webui` | `open-webui/open-webui` | Chart has `-dev` builds — ignore. See holds. |
| Ollama | `ollama/ollama` | `gh ollama/ollama` | (subchart) | Frequent releases; 🟡 only for notable model/runtime support. |
| Pipelines (Open WebUI) | `open-webui/pipelines:main` | — | — | Floating `main` tag → ⚫ (report once). |
| CloudNativePG operator | `cloudnative-pg/cloudnative-pg` | `gh cloudnative-pg/cloudnative-pg` | `cloudnative-pg/cloudnative-pg` | 1.31 restarts Postgres; waiting for 1.31.1 (2026-12-18). |
| Barman Cloud plugin (Postgres backups) | `cloudnative-pg/plugin-barman-cloud` | `gh cloudnative-pg/plugin-barman-cloud` | `cloudnative-pg/plugin-barman-cloud` | Updating it changes the sidecar → Postgres restarts. |
| PostgreSQL | `cloudnative-pg/postgresql:18.x` | WebFetch `https://www.postgresql.org/support/versioning/` | — | Minor releases are mostly security/bug fixes → usually 🔴 or ⚪ by notes. |
| Audiobookshelf | `advplyr/audiobookshelf` | `gh advplyr/audiobookshelf` | (local chart) | |
| Mealie | `mealie-recipes/mealie` | `gh mealie-recipes/mealie` | (local chart) | |
| Artifactory OSS | `jfrog/artifactory-oss` | appVersion of chart | `jfrog/artifactory-oss` | Chart version 107.x ↔ app 7.x. |
| NFS provisioner | `nfs-subdir-external-provisioner` | `gh kubernetes-sigs/nfs-subdir-external-provisioner` | — | Project is slow-moving; note if it looks abandoned. |
| imaginary (Nextcloud previews) | `h2non/imaginary` | `gh h2non/imaginary` | — | |
| Mosquitto | `eclipse-mosquitto:2.0.x` | `hub library/eclipse-mosquitto '^2\.'` | — | Pinned (2.0.23 since 2026-12-18); report new 2.0.x, 🔴 if it is a security release. |
| Redis (Open WebUI) | `redis:7.4.x-alpine` | `hub library/redis '^7\.4'` | — | Set by the Open WebUI chart. |
| HAProxy (host Docker) | `haproxy:3.2.x-alpine` | `hub library/haproxy '^3\.2\.[0-9]+-alpine$'` | — | 3.2 is an LTS branch: stay on it, report new 3.2.x. Public 443/80 goes through it → security matters. |
| WireGuard (host Docker) | `linuxserver/wireguard` (untagged) | `gh linuxserver/docker-wireguard` | — | ⚫ floating tag; report **image age** from ops-versions. |
| Proton Mail Bridge (host Docker) | `shenxn/protonmail-bridge` (untagged) | `gh ProtonMail/proton-bridge` + `hub shenxn/protonmail-bridge` | — | Community image wrapping Proton's bridge; compare its newest tag date to the running image date. |
| OpenVPN ×3 (host Docker) | `openvpn-server:2.7.x` (own image, tag = OpenVPN version) | `gh OpenVPN/openvpn` | — | Alpine-based, built from `docker/openvpn/image`. Public on UDP 1194 and TCP 443/80 → security matters. Update = bump both versions there; Alpine may lag upstream by a few days. |
| Cloudflare DDNS (host Docker) | `favonia/cloudflare-ddns:1.x.y` | `gh favonia/cloudflare-ddns` | — | Pinned in `docker/ddns/docker-compose.yml`. |
| Own apps: LocalMovies, portfolio, swarmui, game-time | — | — | — | Skip (built by Jenkins). |
| Chart-managed helpers (k8s-sidecar, busybox, curl, yq, config-reloader, kube-state-metrics, node-exporter, NFD, NVIDIA toolkit/device-plugin/dcgm) | — | — | — | Skip; they follow their parent chart. |

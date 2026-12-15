# Holds and pins (decisions Nathan made — respect them)

Edit this file in the repo (`docker/kubernetes/claude-ops/host/skills/update-check/holds.md`) and re-run install.sh.
For a held item, don't report the held-back version as an update. Instead report only:
patches on the allowed line, and when the hold's condition looks met ("9.6.1 is out — the wait-for-patch hold can be lifted").

| Component | Hold | Why / until | Since |
|---|---|---|---|
| GPU operator | stay on **v26.3.x** | v26.7.x validator fails with host driver 570 on GeForce. Lift after the host NVIDIA driver is upgraded (needs sudo on len). Report v26.3.x patches only. | 2026-12-06 |
| Open WebUI | stay on **0.13.x** (chart 18.x) | 0.14.0 / chart 19.0.0 is a big release: wait for a patch release (0.14.1+) and a stable (non-dev) chart. | 2026-12-09 |
| Elastic stack | stay on **9.5.x**; eck-stack 0.20.x; eck-operator 3.5.x | 9.6.0 / eck-stack 0.21.0 / eck-operator 3.6.0: wait for patch releases. | 2026-12-09 |
| kube-prometheus-stack | pinned **96.2.1** | Pinned on purpose (unpinned upgrades broke things on 2026-12-05). Report newer versions, but flag majors as "read upgrade notes first". | 2026-12-09 |
| Frigate chart | pinned **7.8.0** | Chart lags the app; app image tag is set in values. Track the app. | — |
| Jenkins chart | pinned (image tag pinned in values) | Track LTS core + security advisories. | — |
| k3s | **upgrade to v1.37.4+ is wanted** (not a hold) | v1.37.3 needs the HelmChartConfig workaround `envoy-gateway/k3s-gateway-api-crd-fix.yaml` (gateway-api-crd retry loop, k3s-io/k3s#15101). When a stable v1.37.4+ is out, report it as 🟡 "upgrade, then delete the HelmChartConfig". | 2026-12-14 |

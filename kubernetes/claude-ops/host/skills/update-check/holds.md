# Holds and pins (decisions Nathan made — respect them)

Edit this file in the repo (`docker/kubernetes/claude-ops/host/skills/update-check/holds.md`) and re-run install.sh.
For a held item, don't report the held-back version as an update. Instead report only:
patches on the allowed line, and when the hold's condition looks met ("9.6.1 is out — the wait-for-patch hold can be lifted").

| Component | Hold | Why / until | Since |
|---|---|---|---|
| GPU operator | stay on **v26.3.x** | v26.7.x validator failed with host driver 570 on GeForce. Host driver is 580 since 2026-12-18, so v26.7.x may work now: retry is planned as a separate change. Until then report v26.3.x patches only. | 2026-12-06 |
| Open WebUI | no hold (lifted 2026-12-17) | Running the chart's own version since 19.3.0 (0.14.3). Its releases often carry undisclosed security fixes ("Security Advisory" in the changelog's Fixed section) → report those as 🔴. | 2026-12-17 |
| Elastic stack | stay on **9.5.x**; eck-stack 0.20.x; eck-operator 3.5.x | 9.6.0 / eck-stack 0.21.0 / eck-operator 3.6.0: wait for patch releases. | 2026-12-09 |
| kube-prometheus-stack | pinned **96.2.1** | Pinned on purpose (unpinned upgrades broke things on 2026-12-05). Report newer versions, but flag majors as "read upgrade notes first". | 2026-12-09 |
| Frigate chart | pinned **7.8.0** | Chart lags the app; app image tag is set in values. Track the app. | — |
| Jenkins chart | pinned (image tag pinned in values) | Track LTS core + security advisories. | — |

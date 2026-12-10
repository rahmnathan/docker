Dashboards provisioned through the Grafana dashboard sidecar (ConfigMaps labeled `grafana_dashboard=1`).

    kubectl create configmap grafana-dashboard-localmovies-streams -n monitoring \
      --from-file=prometheus/dashboards/localmovies-streams.json --dry-run=client -o yaml \
      | kubectl label --local -f - grafana_dashboard=1 -o yaml | kubectl apply -f -

`localmovies-streams.json` is public (Grafana allows anonymous viewers). It reads only the anonymized
Postgres view `media_view_locations` via the `LocalMovies (public view)` datasource
(`prometheus/grafana-datasource-localmovies-public.yaml.tmpl`, role in
`postgres-cloudnative/grafana-public-role.sql`).

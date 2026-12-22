# Keycloak realm as code

`realm.yaml` holds the NathanRahm realm: settings, roles, clients and login flows. The chart runs
[keycloak-config-cli](https://github.com/adorsys/keycloak-config-cli) as a Job on every
install/upgrade; helm waits for it and fails if the import fails.

**Not in git:** users, passwords, role assignments and signing keys. They live in Postgres and its backups.

## Change something

Edit `realm.yaml`, then from `kubernetes/`:

    helm upgrade --install -n keycloak keycloak-realm ./keycloak/realm
    kubectl -n keycloak logs job/keycloak-realm

- Changes made in the admin console to anything listed in `realm.yaml` are overwritten on the next run.
- A client or role removed from `realm.yaml` is deleted from Keycloak, if this tool had applied it before.
- Login flows that are not in `realm.yaml` are always deleted (built-in ones stay).
- After a Keycloak upgrade, use the matching image tag in `values.yaml`.

## Per-app access

Each app client has its own browser flow: first `<flow> login` (existing session or password), then
the `require-…-access` subflow, which refuses users without the app's client role. Keep that check at the
top level of the flow. Inside the `forms` subflow it is skipped for anyone already logged in to another app.

## Secrets

`../realm-secrets.yml` (SOPS, needs the YubiKey) holds the client secrets and the login of the
service account `realm-config`. Apply from `kubernetes/`:

    sops -d keycloak/realm-secrets.yml | kubectl apply -f -

The `frigate` and `ollama` secrets must match the `oidc-client-secret` secrets in the namespaces
frigate, open-webui and swarm-ui.

## New install

1. Apply the secret (above).
2. Install Keycloak (`../values.yml`). With an empty database it creates the `admin` user and the
   `realm-config` service account from the secret.
3. Install this chart, then create users and give them their client roles.

Restoring the Postgres backup instead brings everything back, users included.

## Existing install, once

Apply the secret, then run `./create-client.sh` (asks for the admin password).

The script is safe to rerun. Besides creating the client it gives it the master client scope
`kc-admin-api`: since Keycloak 26.8 the admin API refuses tokens without the audience that scope adds
(every call is 401, "Expected audience not available"). A new install's bootstrap client gets it automatically.

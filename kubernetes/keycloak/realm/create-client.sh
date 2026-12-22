#!/usr/bin/env bash
# One-time (safe to rerun): create the service account that applies realm.yaml in an EXISTING Keycloak.
# (A new install creates it by itself, from the KC_BOOTSTRAP_ADMIN_* values.)
# Needs the secret keycloak-realm-config in the cluster. Asks for the Keycloak admin password.
set -euo pipefail
export SECRET
SECRET=$(kubectl -n keycloak get secret keycloak-realm-config -o jsonpath='{.data.KEYCLOAK_CLIENTSECRET}' | base64 -d)
read -rsp "Password of the Keycloak user 'admin': " PW; echo
printf '%s\n%s\n' "$PW" "$SECRET" | kubectl -n keycloak exec -i keycloak-keycloakx-0 -c keycloak -- bash -c '
  set -e
  read -r PW; read -r SECRET
  C=$(mktemp); trap "rm -f $C" EXIT
  K() { /opt/keycloak/bin/kcadm.sh "$@" --config "$C"; }
  KC_CLI_PASSWORD="$PW" K config credentials --server http://localhost:8080 --realm master --user admin
  ID=$(K get clients -r master -q clientId=realm-config --fields id --format csv --noquotes)
  if [ -z "$ID" ]; then
    printf "{\"clientId\":\"realm-config\",\"description\":\"Applies realm.yaml from git\",\"publicClient\":false,\"standardFlowEnabled\":false,\"directAccessGrantsEnabled\":false,\"serviceAccountsEnabled\":true,\"secret\":\"%s\"}" "$SECRET" |
      K create clients -r master -f -
    ID=$(K get clients -r master -q clientId=realm-config --fields id --format csv --noquotes)
  fi
  K add-roles -r master --uusername service-account-realm-config --rolename admin
  # Since Keycloak 26.8 admin API tokens need the audience this scope adds (else every call is 401)
  SCOPE=$(K get client-scopes -r master --fields id,name --format csv --noquotes | while IFS=, read -r i n; do if [ "$n" = kc-admin-api ]; then echo "$i"; fi; done)
  [ -n "$SCOPE" ] || { echo "client scope kc-admin-api not found" >&2; exit 1; }
  K update clients/$ID/default-client-scopes/$SCOPE -r master
'
echo "Done: client realm-config is ready in the master realm"

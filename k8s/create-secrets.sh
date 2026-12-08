#!/usr/bin/env bash
# Creates the three Phase 1 Secrets (trino-secrets, unity-catalog-secrets,
# postgres-uc-secrets) directly in the cluster. Run this yourself against your
# own kubeconfig — no secret values are ever written into this repo.
#
# Per the migration plan, secrets are ROTATED here, not copied verbatim:
#   - TRINO_SHARED_SECRET: freshly generated
#   - Trino admin password.db: freshly generated password
#   - Postgres password: freshly generated (kept in lockstep across
#     postgres-uc-secrets and unity-catalog-secrets' hibernate.properties)
# R2 storage credentials are the one exception — reused as-is from the existing
# local .env files, since rotating storage credentials isn't part of this move
# (a separate, lower-urgency hygiene item).
#
# Requires: kubectl pointed at the target cluster, docker (for the htpasswd
# one-liner, same as trino/README's existing password.db generation step),
# openssl.
set -euo pipefail
cd "$(dirname "$0")"

NAMESPACE=lakehouse
TRINO_ADMIN_USER="${TRINO_ADMIN_USER:-admin}"

if ! kubectl get namespace "$NAMESPACE" >/dev/null 2>&1; then
  echo "Namespace $NAMESPACE not found — apply k8s/00-namespace.yaml first." >&2
  exit 1
fi

# --- Reuse existing R2 credentials (not rotated) ------------------------------
if [ ! -f ../trino/.env ]; then
  echo "../trino/.env not found — copy trino/.env.example and fill it in first." >&2
  exit 1
fi
if [ ! -f ../unity-catalog/.env ]; then
  echo "../unity-catalog/.env not found — copy unity-catalog/.env.example and fill it in first." >&2
  exit 1
fi
if [ ! -f ../unity-catalog/config/server.properties ]; then
  echo "../unity-catalog/config/server.properties not found — this must already exist" >&2
  echo "locally with real R2 bucket credentials (see unity-catalog/config/server.properties.example)." >&2
  exit 1
fi

# shellcheck disable=SC1091
TRINO_ENV=$(set -a; source ../trino/.env; set +a; \
  echo "R2_ACCOUNT_ID=$R2_ACCOUNT_ID"; \
  echo "R2_ACCESS_KEY_ID=$R2_ACCESS_KEY_ID"; \
  echo "R2_SECRET_ACCESS_KEY=$R2_SECRET_ACCESS_KEY")
eval "$TRINO_ENV"

# shellcheck disable=SC1091
UC_R2_ACCOUNT_ID=$(set -a; source ../unity-catalog/.env; set +a; echo "$R2_ACCOUNT_ID")

# --- Rotate: Trino shared secret ----------------------------------------------
NEW_TRINO_SHARED_SECRET="$(openssl rand -base64 32)"

# --- Rotate: Trino admin password + password.db -------------------------------
NEW_TRINO_ADMIN_PASSWORD="${NEW_TRINO_ADMIN_PASSWORD:-$(openssl rand -base64 18)}"
echo "Generating password.db for user '$TRINO_ADMIN_USER'..."
PASSWORD_DB_CONTENT="$(docker run --rm httpd:2.4-alpine htpasswd -nbB -C 10 "$TRINO_ADMIN_USER" "$NEW_TRINO_ADMIN_PASSWORD")"

# --- Rotate: Postgres password (must match across both secrets) --------------
NEW_POSTGRES_PASSWORD="$(openssl rand -base64 24)"
POSTGRES_USER=uc_admin
POSTGRES_DB=unity_catalog_db

HIBERNATE_PROPERTIES_CONTENT=$(cat <<EOF
hibernate.connection.driver_class=org.postgresql.Driver
hibernate.connection.url=jdbc:postgresql://postgres-uc:5432/${POSTGRES_DB}
hibernate.connection.user=${POSTGRES_USER}
hibernate.connection.password=${NEW_POSTGRES_PASSWORD}
hibernate.hbm2ddl.auto=update
hibernate.show_sql=false
EOF
)

# --- Apply trino-secrets -------------------------------------------------------
echo "Creating trino-secrets..."
kubectl create secret generic trino-secrets -n "$NAMESPACE" \
  --from-literal=CATALOG_MANAGEMENT=dynamic \
  --from-literal=TRINO_SHARED_SECRET="$NEW_TRINO_SHARED_SECRET" \
  --from-literal=R2_ACCOUNT_ID="$R2_ACCOUNT_ID" \
  --from-literal=R2_ACCESS_KEY_ID="$R2_ACCESS_KEY_ID" \
  --from-literal=R2_SECRET_ACCESS_KEY="$R2_SECRET_ACCESS_KEY" \
  --from-file=password.db=<(printf '%s\n' "$PASSWORD_DB_CONTENT") \
  --dry-run=client -o yaml | kubectl apply -f -

# --- Apply unity-catalog-secrets ----------------------------------------------
echo "Creating unity-catalog-secrets..."
kubectl create secret generic unity-catalog-secrets -n "$NAMESPACE" \
  --from-literal=R2_ACCOUNT_ID="$UC_R2_ACCOUNT_ID" \
  --from-file=server.properties=../unity-catalog/config/server.properties \
  --from-file=hibernate.properties=<(printf '%s\n' "$HIBERNATE_PROPERTIES_CONTENT") \
  --dry-run=client -o yaml | kubectl apply -f -

# --- Apply postgres-uc-secrets -------------------------------------------------
echo "Creating postgres-uc-secrets..."
kubectl create secret generic postgres-uc-secrets -n "$NAMESPACE" \
  --from-literal=POSTGRES_USER="$POSTGRES_USER" \
  --from-literal=POSTGRES_PASSWORD="$NEW_POSTGRES_PASSWORD" \
  --from-literal=POSTGRES_DB="$POSTGRES_DB" \
  --dry-run=client -o yaml | kubectl apply -f -

echo ""
echo "=== Done. Save these now — they are not stored anywhere else: ==="
echo "Trino admin login   : $TRINO_ADMIN_USER / $NEW_TRINO_ADMIN_PASSWORD"
echo "Postgres password   : $NEW_POSTGRES_PASSWORD"
echo "==================================================================="

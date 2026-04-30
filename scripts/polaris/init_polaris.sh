#!/bin/bash
set -euo pipefail

echo "=== Polaris Init (CLEAN & SPEC-CORRECT RBAC) ==="

MINIO_ENDPOINT="${MINIO_ENDPOINT:-http://lakehouse-dev-minio:9000}"
POLARIS_URL="${POLARIS_URL:-http://lakehouse-dev-polaris:8181}"
HEALTH_URL="${POLARIS_HEALTH_URL:-http://lakehouse-dev-polaris:8182/q/health}"

CATALOG_NAME="coins"
BUCKET_NAME="coins"
DEFAULT_BASE_LOCATION="s3://${BUCKET_NAME}/"

# =========================================================
# HELPERS
# =========================================================

log() { echo -e "\n🟦 $1"; }

fail() {
  echo -e "\n❌ ERROR: $1"
  exit 1
}

curl_api() {
  local method=$1
  local url=$2
  local data=${3:-}

  if [ -n "$data" ]; then
    curl -s \
      -X "$method" "$url" \
      -H "Authorization: Bearer $TOKEN" \
      -H "Content-Type: application/json" \
      -H "Polaris-Realm: $REALM" \
      -d "$data"
  else
    curl -s \
      -X "$method" "$url" \
      -H "Authorization: Bearer $TOKEN" \
      -H "Polaris-Realm: $REALM"
  fi
}

handle() {
  local code=$1
  local ctx=$2

  if [[ "$code" =~ ^(200|201|204)$ ]]; then
    echo "✅ $ctx"
  elif [[ "$code" == "409" ]]; then
    echo "⚠️ exists: $ctx"
  else
    echo "❌ $ctx failed (HTTP $code)"
    cat /tmp/resp.json
    exit 1
  fi
}

# =========================================================
# GET BOOTSTRAP CREDENTIALS
# =========================================================

[ -z "${POLARIS_BOOTSTRAP_CREDENTIALS:-}" ] && fail "Missing POLARIS_BOOTSTRAP_CREDENTIALS"

IFS=',' read -r REALM CLIENT_ID CLIENT_SECRET <<< "$POLARIS_BOOTSTRAP_CREDENTIALS"

# =========================================================
# WAIT FOR POLARIS
# =========================================================

log "Waiting for Polaris"

until curl -sf "$HEALTH_URL" >/dev/null; do
  sleep 2
done

log "Polaris is up"

# =========================================================
# AUTH (bootstrap principal)
# =========================================================

log "Authenticating"

TOKEN=$(curl -s -X POST "$POLARIS_URL/api/catalog/v1/oauth/tokens" \
  -H "Content-Type: application/x-www-form-urlencoded" \
  -H "Polaris-Realm: $REALM" \
  -d "grant_type=client_credentials" \
  -d "client_id=$CLIENT_ID" \
  -d "client_secret=$CLIENT_SECRET" \
  -d "scope=PRINCIPAL_ROLE:ALL" \
  | jq -r '.access_token')

[ -z "$TOKEN" ] && fail "Auth failed"

log "Authenticated"

# =========================================================
# MINIO
# =========================================================

log "MinIO setup"

mc alias set minio "$MINIO_ENDPOINT" "$MINIO_ROOT_USER" "$MINIO_ROOT_PASSWORD" >/dev/null

mc ls "minio/$BUCKET_NAME" >/dev/null 2>&1 || \
  mc mb "minio/$BUCKET_NAME"

# =========================================================
# CATALOG
# =========================================================

log "Creating catalog"

response=$(curl_api POST \
"$POLARIS_URL/api/management/v1/catalogs" \
"{
  \"name\": \"$CATALOG_NAME\",
  \"type\": \"INTERNAL\",
  \"properties\": {
    \"default-base-location\": \"$DEFAULT_BASE_LOCATION\"
  },
  \"storageConfigInfo\": {
    \"storageType\": \"S3\",
    \"endpoint\": \"$MINIO_ENDPOINT\",
    \"pathStyleAccess\": true,
    \"allowedLocations\": [\"$DEFAULT_BASE_LOCATION\"],
    \"roleArn\": \"arn:aws:iam::000000000000:role/dummy\",
    \"s3RoleArn\": \"arn:aws:iam::000000000000:role/dummy\"
  }
}")

echo "$response"

# =========================================================
# PRINCIPAL
# =========================================================

log "Creating principal 'admin_service'"

response=$(curl_api POST \
"$POLARIS_URL/api/management/v1/principals" \
'{"name":"admin_service","properties": {}}')

CLIENT_ID=$(echo "$response" | jq -r '.credentials.clientId')
CLIENT_SECRET=$(echo "$response" | jq -r '.credentials.clientSecret')


log "Storing credentials in Kubernetes Secret"

if [[ -n "$CLIENT_ID" && "$CLIENT_ID" != "null" && -n "$CLIENT_SECRET" && "$CLIENT_SECRET" != "null" ]]; then
  kubectl create secret generic polaris-init-service-credentials \
    --from-literal=POLARIS_CLIENT_ID="$CLIENT_ID" \
    --from-literal=POLARIS_CLIENT_SECRET="$CLIENT_SECRET" \
    --from-literal=POLARIS_REALM="$REALM" \
    --namespace "${POD_NAMESPACE:-lakehouse}" \
    --dry-run=client \
    -o yaml | kubectl apply -f -
else
  echo "❌ Missing credentials, not writing Kubernetes Secret"
fi

# =========================================================
# PRINCIPAL ROLE
# =========================================================

log "Creating principal role 'service_admin_role'"

response=$(curl_api POST \
"$POLARIS_URL/api/management/v1/principal-roles" \
'{"name":"service_admin_role", "properties": {}}')

echo "$response"

# =========================================================
# CATALOG ROLE
# =========================================================

log "Creating 'catalog role'"

response=$(curl_api POST \
"$POLARIS_URL/api/management/v1/catalogs/$CATALOG_NAME/catalog-roles" \
'{"catalogRole":{"name":"catalog_admin_role"}}')

echo "$response"

# =========================================================
# LINK principal → principal-role
# =========================================================

log "Link principal → role"

response=$(curl_api PUT \
"$POLARIS_URL/api/management/v1/principals/admin_service/principal-roles" \
'{"principalRole":{"name":"service_admin_role"}}')

echo "$response"

# =========================================================
# LINK principal-role → catalog-role
# =========================================================

log "Link principal-role → catalog-role"

response=$(curl_api PUT \
"$POLARIS_URL/api/management/v1/principal-roles/service_admin_role/catalog-roles/$CATALOG_NAME" \
'{"catalogRole":{"name":"catalog_admin_role"}}')

echo "$response"

# =========================================================
# GRANTS (CORRECT PLACE IN POLARIS MODEL)
# =========================================================

grant_privilege() {
  local privilege=$1

  log "Grant $privilege"

  response=$(curl_api PUT \
"$POLARIS_URL/api/management/v1/catalogs/$CATALOG_NAME/catalog-roles/catalog_admin_role/grants" \
"{\"type\": \"catalog\", \"privilege\": \"$privilege\"}")

  echo "$response"
}

log "Granting catalog privileges"

grant_privilege "CATALOG_MANAGE_CONTENT"
grant_privilege "CATALOG_MANAGE_METADATA"

# =========================================================
# DONE
# =========================================================

log "SUCCESS - Polaris bootstrap complete (CLEAN RBAC FLOW)"

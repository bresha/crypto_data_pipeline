#!/bin/bash
set -euo pipefail

echo "=== Polaris Init (CLEAN & SPEC-CORRECT RBAC) ==="

MINIO_ENDPOINT="${MINIO_ENDPOINT:-http://lakehouse-dev-minio:9000}"
POLARIS_URL="${POLARIS_URL:-http://lakehouse-dev-polaris:8181}"
HEALTH_URL="${POLARIS_HEALTH_URL:-http://lakehouse-dev-polaris:8182/q/health}"

CATALOG_NAME="coins"
BUCKET_NAME="coins"
DEFAULT_BASE_LOCATION="s3://${BUCKET_NAME}/"
SERVICE_PRINCIPAL_NAME="${POLARIS_SERVICE_PRINCIPAL_NAME:-admin_service}"
SERVICE_PRINCIPAL_SECRET_NAME="polaris-init-service-credentials"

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

curl_api_with_status() {
  local method=$1
  local url=$2
  local data=${3:-}
  local response_file
  response_file=$(mktemp)

  if [ -n "$data" ]; then
    http_code=$(curl -s \
      -o "$response_file" \
      -w "%{http_code}" \
      -X "$method" "$url" \
      -H "Authorization: Bearer $TOKEN" \
      -H "Content-Type: application/json" \
      -H "Polaris-Realm: $REALM" \
      -d "$data")
  else
    http_code=$(curl -s \
      -o "$response_file" \
      -w "%{http_code}" \
      -X "$method" "$url" \
      -H "Authorization: Bearer $TOKEN" \
      -H "Polaris-Realm: $REALM")
  fi

  API_RESPONSE=$(cat "$response_file")
  rm -f "$response_file"
}

require_http_status() {
  local expected_codes=$1
  local context=$2

  if [[ ! " $expected_codes " =~ " $http_code " ]]; then
    echo
    echo "$API_RESPONSE"
    fail "$context failed (HTTP $http_code)"
  fi
}

fetch_service_token() {
  local client_id=$1
  local client_secret=$2
  local response_file
  response_file=$(mktemp)

  service_token_http_code=$(curl -s \
    -o "$response_file" \
    -w "%{http_code}" \
    -X POST "$POLARIS_URL/api/catalog/v1/oauth/tokens" \
    -H "Content-Type: application/x-www-form-urlencoded" \
    -H "Polaris-Realm: $REALM" \
    -d "grant_type=client_credentials" \
    -d "client_id=$client_id" \
    -d "client_secret=$client_secret" \
    -d "scope=PRINCIPAL_ROLE:ALL")

  service_token=$(jq -r '.access_token // empty' "$response_file")
  rm -f "$response_file"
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

if [[ -z "$TOKEN" || "$TOKEN" == "null" ]]; then
  fail "Auth failed"
fi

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

curl_api_with_status POST \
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
}"
response="$API_RESPONSE"
require_http_status "200 201 409" "Creating catalog"

echo "$response"

# =========================================================
# PRINCIPAL
# =========================================================

log "Creating principal '$SERVICE_PRINCIPAL_NAME'"
STORE_SERVICE_CREDENTIALS=false

curl_api_with_status POST \
"$POLARIS_URL/api/management/v1/principals" \
"{\"principal\":{\"name\":\"$SERVICE_PRINCIPAL_NAME\",\"properties\": {}},\"credentialRotationRequired\": false}"
response="$API_RESPONSE"

if [[ "$http_code" == "409" ]]; then
  log "Principal exists; reusing credentials from Kubernetes Secret"
  CLIENT_ID=$(kubectl get secret "$SERVICE_PRINCIPAL_SECRET_NAME" \
    --namespace "${POD_NAMESPACE:-lakehouse}" \
    -o jsonpath='{.data.POLARIS_CLIENT_ID}' 2>/dev/null | base64 -d || true)
  CLIENT_SECRET=$(kubectl get secret "$SERVICE_PRINCIPAL_SECRET_NAME" \
    --namespace "${POD_NAMESPACE:-lakehouse}" \
    -o jsonpath='{.data.POLARIS_CLIENT_SECRET}' 2>/dev/null | base64 -d || true)

  if [[ -n "$CLIENT_ID" && -n "$CLIENT_SECRET" ]]; then
    fetch_service_token "$CLIENT_ID" "$CLIENT_SECRET"
  else
    service_token_http_code=""
    service_token=""
  fi

  if [[ "$service_token_http_code" == "200" && -n "$service_token" ]]; then
    log "Existing service credentials are valid"
  else
    SERVICE_PRINCIPAL_NAME="${SERVICE_PRINCIPAL_NAME}-$(date +%s)"
    log "Existing service credentials are missing or invalid; creating '$SERVICE_PRINCIPAL_NAME'"
    curl_api_with_status POST \
    "$POLARIS_URL/api/management/v1/principals" \
    "{\"principal\":{\"name\":\"$SERVICE_PRINCIPAL_NAME\",\"properties\": {}},\"credentialRotationRequired\": false}"
    response="$API_RESPONSE"
    require_http_status "200 201" "Creating replacement principal"
    CLIENT_ID=$(echo "$response" | jq -r '.credentials.clientId')
    CLIENT_SECRET=$(echo "$response" | jq -r '.credentials.clientSecret')
    STORE_SERVICE_CREDENTIALS=true
  fi
else
  require_http_status "200 201" "Creating principal"
  CLIENT_ID=$(echo "$response" | jq -r '.credentials.clientId')
  CLIENT_SECRET=$(echo "$response" | jq -r '.credentials.clientSecret')
  STORE_SERVICE_CREDENTIALS=true
fi

if [[ -z "${CLIENT_ID:-}" || "$CLIENT_ID" == "null" || -z "${CLIENT_SECRET:-}" || "$CLIENT_SECRET" == "null" ]]; then
  fail "Missing credentials for service principal '$SERVICE_PRINCIPAL_NAME'"
fi

if [[ "$STORE_SERVICE_CREDENTIALS" == "true" ]]; then
  log "Storing credentials in Kubernetes Secret"

  kubectl create secret generic "$SERVICE_PRINCIPAL_SECRET_NAME" \
    --from-literal=POLARIS_CLIENT_ID="$CLIENT_ID" \
    --from-literal=POLARIS_CLIENT_SECRET="$CLIENT_SECRET" \
    --from-literal=POLARIS_REALM="$REALM" \
    --namespace "${POD_NAMESPACE:-lakehouse}" \
    --dry-run=client \
    -o yaml | kubectl apply -f -
fi

# =========================================================
# PRINCIPAL ROLE
# =========================================================

log "Creating principal role 'service_admin_role'"

curl_api_with_status POST \
"$POLARIS_URL/api/management/v1/principal-roles" \
'{"principalRole":{"name":"service_admin_role", "properties": {}}}'
response="$API_RESPONSE"
require_http_status "200 201 409" "Creating principal role"

echo "$response"

# =========================================================
# CATALOG ROLE
# =========================================================

log "Creating 'catalog role'"

curl_api_with_status POST \
"$POLARIS_URL/api/management/v1/catalogs/$CATALOG_NAME/catalog-roles" \
'{"catalogRole":{"name":"catalog_admin_role"}}'
response="$API_RESPONSE"
require_http_status "200 201 409" "Creating catalog role"

echo "$response"

# =========================================================
# LINK principal → principal-role
# =========================================================

log "Link principal → role"

curl_api_with_status PUT \
"$POLARIS_URL/api/management/v1/principals/$SERVICE_PRINCIPAL_NAME/principal-roles" \
'{"principalRole":{"name":"service_admin_role"}}'
response="$API_RESPONSE"
require_http_status "200 201 204 409" "Linking principal to principal role"

echo "$response"

# =========================================================
# LINK principal-role → catalog-role
# =========================================================

log "Link principal-role → catalog-role"

curl_api_with_status PUT \
"$POLARIS_URL/api/management/v1/principal-roles/service_admin_role/catalog-roles/$CATALOG_NAME" \
'{"catalogRole":{"name":"catalog_admin_role"}}'
response="$API_RESPONSE"
require_http_status "200 201 204 409" "Linking principal role to catalog role"

echo "$response"

# =========================================================
# GRANTS (CORRECT PLACE IN POLARIS MODEL)
# =========================================================

grant_privilege() {
  local privilege=$1

  log "Grant $privilege"

  curl_api_with_status PUT \
"$POLARIS_URL/api/management/v1/catalogs/$CATALOG_NAME/catalog-roles/catalog_admin_role/grants" \
"{\"grant\": {\"type\": \"catalog\", \"privilege\": \"$privilege\"}}"
  response="$API_RESPONSE"
  require_http_status "200 201 204 409" "Granting $privilege"

  echo "$response"
}

log "Granting catalog privileges"

grant_privilege "CATALOG_MANAGE_CONTENT"
grant_privilege "CATALOG_MANAGE_METADATA"

# =========================================================
# DONE
# =========================================================

log "SUCCESS - Polaris bootstrap complete (CLEAN RBAC FLOW)"

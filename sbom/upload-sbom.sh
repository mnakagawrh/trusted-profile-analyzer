#!/usr/bin/env bash
# SBOM を TPA の REST API（v3）でアップロードする。
# oc login した状態で実行する。cli クライアントのシークレットはクラスタの Secret から読む。
#
#   ./upload-sbom.sh juice-shop-v15.0.0.cdx.json [ラベルの値（例: juice-shop:v15.0.0）]
set -euo pipefail

FILE=${1:?SBOM ファイルを指定してください}
IMAGE_LABEL=${2:-$(basename "$FILE" .cdx.json)}

DOMAIN=$(oc get ingresscontroller default -n openshift-ingress-operator -o jsonpath='{.status.domain}')
TPA_URL="https://server-trusted-profile-analyzer.${DOMAIN}"
ISSUER="https://sso.${DOMAIN}/realms/tpa"
CLI_SECRET=$(oc get secret tpa-realm-secrets -n keycloak -o jsonpath='{.data.cli-secret}' | base64 -d)

TOKEN=$(curl -sf -d grant_type=client_credentials -d client_id=cli -d client_secret="${CLI_SECRET}" \
  "${ISSUER}/protocol/openid-connect/token" | jq -r .access_token)

echo "Uploading ${FILE} to ${TPA_URL}"
curl -sf -X POST \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/octet-stream" \
  --data-binary "@${FILE}" \
  "${TPA_URL}/api/v3/sbom?format=cyclonedx&labels.source=syft&labels.image=${IMAGE_LABEL}" | jq .

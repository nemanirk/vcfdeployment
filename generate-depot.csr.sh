#!/usr/bin/env bash
#
# Generates a 4096-bit RSA Private Key, CSR, and OpenSSL .cfg file
# ready for signing with VMCA via `openssl x509 -extensions req_ext -extfile ...`

set -euo pipefail

# ==============================================================================
# Configuration Variables (Edit to match your Photon VM)
# ==============================================================================
DEPOT_FQDN="depot.rainpole.io"
DEPOT_IP="10.11.10.29"
COUNTRY="US"
STATE="California"
LOCALITY="Palo Alto"
ORG="Rainpole"
ORG_UNIT="IT"
OUTPUT_DIR="/tmp/certs"

# ==============================================================================
# Generate Config (.cfg), Key (.key), and CSR (.csr)
# ==============================================================================
mkdir -p "${OUTPUT_DIR}"

CFG_FILE="${OUTPUT_DIR}/${DEPOT_FQDN}.cfg"
KEY_FILE="${OUTPUT_DIR}/${DEPOT_FQDN}.key"
CSR_FILE="${OUTPUT_DIR}/${DEPOT_FQDN}.csr"

cat > "${CFG_FILE}" <<EOF
[req]
default_bits       = 4096
prompt             = no
default_md         = sha256
req_extensions     = req_ext
distinguished_name = dn

[dn]
C  = ${COUNTRY}
ST = ${STATE}
L  = ${LOCALITY}
O  = ${ORG}
OU = ${ORG_UNIT}
CN = ${DEPOT_FQDN}

[req_ext]
subjectAltName = @alt_names
keyUsage = critical, digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth

[alt_names]
DNS.1 = ${DEPOT_FQDN}
IP.1  = ${DEPOT_IP}
EOF

openssl req -new -nodes \
  -newkey rsa:4096 \
  -keyout "${KEY_FILE}" \
  -out "${CSR_FILE}" \
  -config "${CFG_FILE}"

chmod 600 "${KEY_FILE}"

echo "========================================================="
echo " GENERATED FILES"
echo " Config: ${CFG_FILE}"
echo " Key:    ${KEY_FILE}"
echo " CSR:    ${CSR_FILE}"
echo "========================================================="
echo ""
echo "Verify SANs in CSR:"
openssl req -in "${CSR_FILE}" -noout -text | grep -A1 "Subject Alternative Name"
echo ""
echo "Next steps on vCenter Server:"
echo "  1. Copy ${CSR_FILE} and ${CFG_FILE} to /root/ on vCenter."
echo "  2. Run on vCenter:"
echo "     openssl x509 -req -days 730 -in /root/${DEPOT_FQDN}.csr \\"
echo "       -CA /var/lib/vmware/vmca/root.cer \\"
echo "       -CAkey /var/lib/vmware/vmca/privatekey.pem \\"
echo "       -CAcreateserial -out /root/${DEPOT_FQDN}.leaf.crt -sha256 \\"
echo "       -extensions req_ext -extfile /root/${DEPOT_FQDN}.cfg"
echo ""
echo "  3. Combine leaf + VMCA root into a full-chain cert:"
echo "     cat /root/${DEPOT_FQDN}.leaf.crt /var/lib/vmware/vmca/root.cer > /root/${DEPOT_FQDN}.crt"
echo ""
echo "  4. Copy /root/${DEPOT_FQDN}.crt back to ${OUTPUT_DIR}/${DEPOT_FQDN}.crt on this Photon VM."

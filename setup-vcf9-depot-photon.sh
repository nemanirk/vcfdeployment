#!/usr/bin/env bash
#
# Sets up an HTTPS Offline Depot Web Server for VCF 9.x on Photon OS 5
# Aligns with Broadcom TechDocs:
#   - Auto-detects unformatted disks, formats (ext4), mounts to /var/www/html, updates /etc/fstab
#   - Updates Photon repos to packages.broadcom.com and refreshes tdnf cache
#   - Applies custom TLS cert & key to /etc/httpd/conf/server.{crt,key} (0400 root:root)
#   - Enables mod_ssl, mod_socache_shmcb, mod_rewrite, mod_headers (path-independent)
#   - Applies exact Broadcom TechDoc granular <Directory> auth blocks (vSAN HCL & UMDS open)
#   - Configures iptables (ports 80 & 443) and persists to /etc/systemd/scripts/ip4save

set -euo pipefail

# ==============================================================================
# Configuration Variables (Edit to match your environment)
# ==============================================================================
DEPOT_FQDN="depot.rainpole.io"            # FQDN of this Photon VM
DEPOT_IP="10.11.10.29"                  # Static IP of this Photon VM
DEPOT_ADMIN_EMAIL="operations@rainpole.io"
DEPOT_PORT="443"                          # HTTPS port (default: 443)
DEPOT_DIR="/var/www/html"                 # Broadcom TechDoc default DocumentRoot
DEPOT_OS_USER="vcfdepot"                  # Dedicated non-root user for vcf-download-tool
DEPOT_AUTH_USER="depot-user"              # HTTP Basic Auth username
DEPOT_AUTH_PASS="VMw@re1!"                # HTTP Basic Auth password

# Paths (Photon OS 5 Apache defaults)
HTTPD_CONF="/etc/httpd/conf/httpd.conf"
HTTPD_EXTRA_DIR="/etc/httpd/conf/extra"
DEPOT_VHOST_CONF="${HTTPD_EXTRA_DIR}/httpd-vcf-depot.conf"
SSL_CERT_DEST="/etc/httpd/conf/server.crt"
SSL_KEY_DEST="/etc/httpd/conf/server.key"
SSL_CHAIN_DEST="/etc/httpd/conf/ca-chain.crt"
HTPASSWD_FILE="/etc/httpd/conf/.htpasswd"

# Input certificate paths (populated via CLI flags)
INPUT_CERT=""
INPUT_KEY=""
INPUT_CA_CHAIN=""

usage() {
  cat <<EOF
Usage: sudo $0 -c <cert_file> -k <key_file> [-a <ca_chain_file>]

Options:
  -c, --cert      Path to custom TLS certificate file (PEM/combined chain, required)
  -k, --key       Path to custom private key file (PEM format, required)
  -a, --ca-chain  Path to separate CA chain file (PEM format, optional)
  -h, --help      Show this help message
EOF
  exit 1
}

# ==============================================================================
# Parse CLI Arguments
# ==============================================================================
while [[ $# -gt 0 ]]; do
  case "$1" in
    -c|--cert)     INPUT_CERT="${2:-}"; shift 2 ;;
    -k|--key)      INPUT_KEY="${2:-}"; shift 2 ;;
    -a|--ca-chain) INPUT_CA_CHAIN="${2:-}"; shift 2 ;;
    -h|--help)     usage ;;
    *)             echo "ERROR: Unknown option: $1" >&2; usage ;;
  esac
done

# ==============================================================================
# Pre-flight Checks
# ==============================================================================
if [[ "${EUID}" -ne 0 ]]; then
  echo "ERROR: Run this script as root (or with sudo)." >&2
  exit 1
fi

if [[ -z "${INPUT_CERT}" || -z "${INPUT_KEY}" ]]; then
  echo "ERROR: Both --cert (-c) and --key (-k) are required." >&2
  usage
fi

for f in "${INPUT_CERT}" "${INPUT_KEY}"; do
  if [[ ! -f "${f}" || ! -r "${f}" ]]; then
    echo "ERROR: File not found or not readable: ${f}" >&2
    exit 1
  fi
done

if [[ -n "${INPUT_CA_CHAIN}" && ( ! -f "${INPUT_CA_CHAIN}" || ! -r "${INPUT_CA_CHAIN}" ) ]]; then
  echo "ERROR: CA chain file not found or not readable: ${INPUT_CA_CHAIN}" >&2
  exit 1
fi

echo "==> Starting VCF 9 Offline Depot setup on Photon OS..."

# ==============================================================================
# 1. Detect, Format, Mount, and Persist Unformatted Disk
# ==============================================================================
setup_depot_disk() {
  mkdir -p "${DEPOT_DIR}"

  if mountpoint -q "${DEPOT_DIR}"; then
    echo "==> ${DEPOT_DIR} is already mounted. Skipping disk format/mount."
    return 0
  fi

  echo "==> Scanning for unformatted, unmounted disks..."
  local -a CANDIDATE_DISKS=()
  local -a CANDIDATE_LABELS=()

  while read -r dev size; do
    if lsblk -nr -o TYPE "${dev}" | grep -q '^part$'; then continue; fi
    if blkid "${dev}" >/dev/null 2>&1; then continue; fi
    if findmnt -n "${dev}" >/dev/null 2>&1; then continue; fi
    CANDIDATE_DISKS+=("${dev}")
    CANDIDATE_LABELS+=("${dev} (${size})")
  done < <(lsblk -dnp -o NAME,TYPE,SIZE | awk '$2 == "disk" {print $1, $3}')

  if [[ ${#CANDIDATE_DISKS[@]} -eq 0 ]]; then
    echo "WARNING: No unformatted disks detected."
    read -r -p "Continue using the root filesystem for ${DEPOT_DIR}? (y/N): " cont
    if [[ ! "${cont}" =~ ^[Yy]$ ]]; then
      echo "Aborted. Attach an unformatted disk and re-run."
      exit 1
    fi
    return 0
  fi

  echo ""
  echo "Unformatted disks found:"
  for i in "${!CANDIDATE_LABELS[@]}"; do
    printf "  [%d] %s\n" "$((i + 1))" "${CANDIDATE_LABELS[$i]}"
  done
  echo "  [0] Skip disk formatting (use existing filesystem)"
  echo ""

  local choice=""
  while true; do
    read -r -p "Select a disk to format as ext4 and mount to ${DEPOT_DIR} [0-${#CANDIDATE_DISKS[@]}]: " choice
    if [[ "${choice}" =~ ^[0-9]+$ ]] && (( choice >= 0 && choice <= ${#CANDIDATE_DISKS[@]} )); then
      break
    fi
    echo "Invalid selection. Enter a number between 0 and ${#CANDIDATE_DISKS[@]}."
  done

  if [[ "${choice}" -eq 0 ]]; then
    echo "==> Skipping disk formatting."
    return 0
  fi

  local SELECTED_DISK="${CANDIDATE_DISKS[$((choice - 1))]}"
  echo ""
  echo "WARNING: All data on ${SELECTED_DISK} will be permanently erased!"
  read -r -p "Type 'yes' to confirm formatting ${SELECTED_DISK} as ext4: " confirm
  if [[ "${confirm}" != "yes" ]]; then
    echo "Aborted by user."
    exit 1
  fi

  echo "==> Formatting ${SELECTED_DISK} with ext4..."
  mkfs.ext4 -F -L vcf_depot "${SELECTED_DISK}"

  local DISK_UUID
  DISK_UUID=$(blkid -s UUID -o value "${SELECTED_DISK}")
  if [[ -z "${DISK_UUID}" ]]; then
    echo "ERROR: Failed to retrieve UUID for ${SELECTED_DISK}." >&2
    exit 1
  fi

  echo "==> Adding UUID=${DISK_UUID} to /etc/fstab..."
  cp -n /etc/fstab /etc/fstab.bak
  if ! grep -q "${DISK_UUID}" /etc/fstab; then
    echo "UUID=${DISK_UUID}  ${DEPOT_DIR}  ext4  defaults,nofail  0  2" >> /etc/fstab
  fi

  echo "==> Mounting ${DEPOT_DIR}..."
  systemctl daemon-reload
  mount -a

  if ! mountpoint -q "${DEPOT_DIR}"; then
    echo "ERROR: Failed to mount ${SELECTED_DISK} to ${DEPOT_DIR}." >&2
    exit 1
  fi

  echo "==> Successfully mounted ${SELECTED_DISK} to ${DEPOT_DIR}."
  df -h "${DEPOT_DIR}"
}

setup_depot_disk

# ==============================================================================
# 2. Update Photon Repos, Refresh Cache & Install Apache (httpd) and OpenSSL
# ==============================================================================
echo "==> Updating Photon OS repo URLs to packages.broadcom.com..."
if grep -rl 'packages\.vmware\.com' /etc/yum.repos.d/*.repo >/dev/null 2>&1; then
  sed -i 's/packages\.vmware\.com/packages.broadcom.com/g' /etc/yum.repos.d/*.repo
fi

echo "==> Refreshing tdnf metadata cache..."
tdnf clean all
tdnf makecache

echo "==> Installing Apache (httpd) and OpenSSL via tdnf..."
tdnf install -y httpd openssl

# ==============================================================================
# 3. Validate & Install Custom TLS Certificate and Key
# ==============================================================================
echo "==> Validating custom certificate and private key..."
CERT_PUB=$(openssl x509 -in "${INPUT_CERT}" -pubkey -noout)
KEY_PUB=$(openssl pkey -in "${INPUT_KEY}" -pubout)

if [[ "${CERT_PUB}" != "${KEY_PUB}" ]]; then
  echo "ERROR: The provided certificate and private key do not match." >&2
  exit 1
fi

cp "${INPUT_CERT}" "${SSL_CERT_DEST}"
cp "${INPUT_KEY}" "${SSL_KEY_DEST}"
chown root:root "${SSL_KEY_DEST}" "${SSL_CERT_DEST}"
chmod 0400 "${SSL_KEY_DEST}" "${SSL_CERT_DEST}"

SSL_CHAIN_DIRECTIVE=""
if [[ -n "${INPUT_CA_CHAIN}" ]]; then
  cp "${INPUT_CA_CHAIN}" "${SSL_CHAIN_DEST}"
  chown root:root "${SSL_CHAIN_DEST}"
  chmod 0400 "${SSL_CHAIN_DEST}"
  SSL_CHAIN_DIRECTIVE="    SSLCertificateChainFile \"${SSL_CHAIN_DEST}\""
fi

# ==============================================================================
# 4. Create Dedicated Non-Root User & Set Initial Depot Permissions
# ==============================================================================
echo "==> Configuring dedicated non-root user (${DEPOT_OS_USER}) and ${DEPOT_DIR}..."
if ! id -u "${DEPOT_OS_USER}" >/dev/null 2>&1; then
  useradd -m -s /bin/bash -G apache "${DEPOT_OS_USER}"
else
  usermod -aG apache "${DEPOT_OS_USER}"
fi

# Remove default Apache index file per Broadcom TechDoc
rm -f "${DEPOT_DIR}/index.html"

chmod 755 /var/www
chown -R "${DEPOT_OS_USER}:apache" "${DEPOT_DIR}"
chmod 2755 "${DEPOT_DIR}"

# ==============================================================================
# 5. Configure HTTP Basic Authentication
# ==============================================================================
echo "==> Configuring HTTP Basic Authentication (${HTPASSWD_FILE})..."
htpasswd -cbB "${HTPASSWD_FILE}" "${DEPOT_AUTH_USER}" "${DEPOT_AUTH_PASS}"
chown apache:apache "${HTPASSWD_FILE}"
chmod 0400 "${HTPASSWD_FILE}"

# ==============================================================================
# 6. Configure Apache (httpd) Modules, DocumentRoot & Broadcom TechDoc VHost
# ==============================================================================
echo "==> Enabling required Apache modules in ${HTTPD_CONF}..."
cp -n "${HTTPD_CONF}" "${HTTPD_CONF}.bak"

# Path-independent uncomment for Photon OS 5 httpd.conf
sed -i -E 's/^#(LoadModule (ssl_module|socache_shmcb_module|rewrite_module|headers_module) )/\1/' "${HTTPD_CONF}"

# Align main httpd.conf DocumentRoot with /var/www/html
sed -i "s|DocumentRoot \"/etc/httpd/html\"|DocumentRoot \"${DEPOT_DIR}\"|" "${HTTPD_CONF}"
sed -i "s|<Directory \"/etc/httpd/html\"|<Directory \"${DEPOT_DIR}\"|" "${HTTPD_CONF}"

if grep -qE '^#?ServerName ' "${HTTPD_CONF}"; then
  sed -i "s|^#\\?ServerName .*|ServerName ${DEPOT_FQDN}:80|" "${HTTPD_CONF}"
else
  echo "ServerName ${DEPOT_FQDN}:80" >> "${HTTPD_CONF}"
fi

if ! grep -q "^EnableSendfile On" "${HTTPD_CONF}"; then
  echo "EnableSendfile On" >> "${HTTPD_CONF}"
fi

# Disable default httpd-ssl.conf to avoid port 443 conflict with httpd-vcf-depot.conf
sed -i 's|^Include conf/extra/httpd-ssl.conf|#Include conf/extra/httpd-ssl.conf|' "${HTTPD_CONF}"

echo "==> Writing VCF Offline Depot VirtualHost configuration (${DEPOT_VHOST_CONF})..."
cat > "${DEPOT_VHOST_CONF}" <<EOF
Listen ${DEPOT_PORT} https

SSLSessionCache "shmcb:/var/run/httpd/ssl_scache(512000)"
SSLSessionCacheTimeout 300

<VirtualHost *:80>
    ServerName ${DEPOT_FQDN}
    RewriteEngine On
    RewriteCond %{HTTPS} off
    RewriteRule ^(.*)\$ https://%{HTTP_HOST}%{REQUEST_URI} [L,R=301]
</VirtualHost>

<VirtualHost *:${DEPOT_PORT}>
    ServerAdmin ${DEPOT_ADMIN_EMAIL}
    ServerName ${DEPOT_FQDN}:${DEPOT_PORT}
    DocumentRoot "${DEPOT_DIR}"

    ErrorLog "/var/log/httpd/vcf_depot_error_log"
    CustomLog "/var/log/httpd/vcf_depot_access_log" combined

    SSLEngine on
    SSLProtocol -all +TLSv1.2 +TLSv1.3
    SSLCipherSuite HIGH:!aNULL:!MD5:!3DES
    SSLHonorCipherOrder on

    SSLCertificateFile "${SSL_CERT_DEST}"
    SSLCertificateKeyFile "${SSL_KEY_DEST}"
${SSL_CHAIN_DIRECTIVE}

    # Optimization for large VCF binary downloads
    Timeout 3600

    <Directory "${DEPOT_DIR}">
        Options +Indexes +FollowSymLinks
        AllowOverride None
        Require all granted
    </Directory>

    # Broadcom TechDoc: Granular Authentication & Access Rules
    <Directory "${DEPOT_DIR}/PROD/COMP">
        AuthType Basic
        AuthName "Basic Authentication"
        AuthUserFile "${HTPASSWD_FILE}"
        Require valid-user
    </Directory>

    <Directory "${DEPOT_DIR}/PROD/metadata">
        AuthType Basic
        AuthName "Basic Authentication"
        AuthUserFile "${HTPASSWD_FILE}"
        Require valid-user
    </Directory>

    <Directory "${DEPOT_DIR}/PROD/COMP/Compatibility/VxrailCompatibilityData.json">
        # VxRail VVS Cookie Validation
        <If "%{HTTP:Cookie} == 'ngssosession=ngsso-token'">
            Require all granted
        </If>
    </Directory>

    <Directory "${DEPOT_DIR}/PROD/vsan/hcl">
        Require all granted
    </Directory>

    # Alias statements for vSAN HCL compatibility
    Alias /products/v1/bundles/lastupdatedtime "${DEPOT_DIR}/PROD/vsan/hcl/lastupdatedtime.json"
    Alias /products/v1/bundles/all "${DEPOT_DIR}/PROD/vsan/hcl/all.json"

    # Needed if UMDS downloads are present
    <Directory "${DEPOT_DIR}/umds-patch-store">
        Require all granted
    </Directory>
</VirtualHost>
EOF

if ! grep -q "Include conf/extra/httpd-vcf-depot.conf" "${HTTPD_CONF}"; then
  echo "Include conf/extra/httpd-vcf-depot.conf" >> "${HTTPD_CONF}"
fi

# ==============================================================================
# 7. Configure Photon OS Firewall (iptables)
# ==============================================================================
echo "==> Opening TCP ports 80 and ${DEPOT_PORT} in iptables..."
for port in 80 "${DEPOT_PORT}"; do
  if ! iptables -C INPUT -p tcp --dport "${port}" -j ACCEPT >/dev/null 2>&1; then
    iptables -A INPUT -p tcp --dport "${port}" -j ACCEPT
  fi
done

if [[ -x /etc/systemd/scripts/ip4save ]]; then
  /etc/systemd/scripts/ip4save
else
  iptables-save > /etc/systemd/scripts/ip4save
fi

# ==============================================================================
# 8. Validate, Start Apache & Smoke Test
# ==============================================================================
echo "==> Validating Apache configuration..."
httpd -t

echo "==> Enabling and restarting httpd..."
systemctl enable httpd
systemctl restart httpd

echo "==> Running HTTPS smoke test..."
HTTP_CODE=$(curl -sk -o /dev/null -w "%{http_code}" "https://${DEPOT_IP}:${DEPOT_PORT}/")

if [[ "${HTTP_CODE}" == "200" ]]; then
  echo "========================================================="
  echo " DEPLOYMENT COMPLETE"
  echo " URL:         https://${DEPOT_FQDN}:${DEPOT_PORT}"
  echo " Storage:     ${DEPOT_DIR}"
  echo " Credentials: ${DEPOT_AUTH_USER} / ${DEPOT_AUTH_PASS}"
  echo "========================================================="
else
  echo "WARNING: Expected HTTP 200 but got HTTP ${HTTP_CODE}. Check /var/log/httpd/vcf_depot_error_log." >&2
  exit 1
fi

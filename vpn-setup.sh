#!/bin/bash
#
# VPN Server Setup Script — IKEv2 + L2TP/IPsec
# Using strongSwan on Ubuntu/Debian
#
# Usage: bash vpn-setup.sh
#

set -e

# ============================================
# CONFIGURATION — EDIT THESE VALUES
# ============================================
VPN_SERVER_IP="38.135.122.139"
VPN_SERVER_HOSTNAME="s731289.foxcdn.net"

# VPN user credentials (change these!)
VPN_USER="vpnuser"
VPN_PASSWORD="Str0ng!VpnPass#2026"

# IPsec Pre-Shared Key for L2TP (change this!)
VPN_IPSEC_PSK="YourPreSharedKey2026!Secure"

# ============================================
# DO NOT EDIT BELOW THIS LINE
# ============================================

export DEBIAN_FRONTEND=noninteractive

echo "========================================"
echo " VPN Server Setup — IKEv2 + L2TP/IPsec"
echo "========================================"
echo ""
echo "Server IP: $VPN_SERVER_IP"
echo ""

# --- Detect OS ---
if [ -f /etc/os-release ]; then
    . /etc/os-release
    OS=$ID
    OS_VERSION=$VERSION_ID
else
    echo "ERROR: Cannot detect OS. This script supports Ubuntu/Debian only."
    exit 1
fi

echo "Detected OS: $OS $OS_VERSION"

if [[ "$OS" != "ubuntu" && "$OS" != "debian" ]]; then
    echo "ERROR: This script only supports Ubuntu and Debian."
    exit 1
fi

# --- Update system ---
echo ""
echo "[1/8] Updating system packages..."
apt-get update -y
apt-get upgrade -y

# --- Install strongSwan and dependencies ---
echo ""
echo "[2/8] Installing strongSwan and dependencies..."
apt-get install -y strongswan strongswan-pki libcharon-extra-plugins \
    libcharon-extauth-plugins libstrongswan-extra-plugins \
    xl2tpd ppp iptables-persistent

# --- Generate CA and server certificates for IKEv2 ---
echo ""
echo "[3/8] Generating certificates for IKEv2..."

mkdir -p /etc/ipsec.d/{cacerts,certs,private}

# Generate CA key and certificate
if [ ! -f /etc/ipsec.d/private/ca-key.pem ]; then
    pki --gen --type rsa --size 4096 --outform pem > /etc/ipsec.d/private/ca-key.pem

    pki --self --ca --lifetime 3650 \
        --in /etc/ipsec.d/private/ca-key.pem \
        --type rsa \
        --dn "CN=VPN Root CA" \
        --outform pem > /etc/ipsec.d/cacerts/ca-cert.pem

    echo "CA certificate generated."
else
    echo "CA certificate already exists, skipping."
fi

# Generate server key and certificate
if [ ! -f /etc/ipsec.d/private/server-key.pem ]; then
    pki --gen --type rsa --size 4096 --outform pem > /etc/ipsec.d/private/server-key.pem

    pki --pub --in /etc/ipsec.d/private/server-key.pem --type rsa | \
        pki --issue --lifetime 1825 \
        --cacert /etc/ipsec.d/cacerts/ca-cert.pem \
        --cakey /etc/ipsec.d/private/ca-key.pem \
        --dn "CN=$VPN_SERVER_IP" \
        --san "$VPN_SERVER_IP" \
        --san "$VPN_SERVER_HOSTNAME" \
        --san "@$VPN_SERVER_IP" \
        --flag serverAuth --flag ikeIntermediate \
        --outform pem > /etc/ipsec.d/certs/server-cert.pem

    echo "Server certificate generated."
else
    echo "Server certificate already exists, skipping."
fi

# --- Configure strongSwan (ipsec.conf) ---
echo ""
echo "[4/8] Configuring strongSwan..."

cat > /etc/ipsec.conf << 'IPSECCONF'
config setup
    charondebug="ike 1, knl 1, cfg 0"
    uniqueids=no

# IKEv2 connection
conn ikev2-vpn
    auto=add
    compress=no
    type=tunnel
    keyexchange=ikev2
    fragmentation=yes
    forceencaps=yes
    dpdaction=clear
    dpddelay=300s
    rekey=no
    left=%any
    leftid=SERVER_IP
    leftcert=server-cert.pem
    leftsendcert=always
    leftsubnet=0.0.0.0/0
    right=%any
    rightid=%any
    rightauth=eap-mschapv2
    rightsourceip=10.10.10.0/24
    rightdns=8.8.8.8,8.8.4.4
    rightsendcert=never
    eap_identity=%identity
    ike=chacha20poly1305-sha512-curve25519-prfsha512,aes256gcm16-sha384-prfsha384-ecp384,aes256-sha1-modp1024,aes128-sha1-modp1024,3des-sha1-modp1024!
    esp=chacha20poly1305-sha512,aes256gcm16-ecp384,aes256-sha256,aes256-sha1,3des-sha1!

# L2TP/IPsec connection
conn l2tp-vpn
    auto=add
    type=transport
    keyexchange=ikev1
    authby=secret
    leftprotoport=17/1701
    rekey=no
    left=%any
    leftid=SERVER_IP
    right=%any
    rightprotoport=17/%any
    ike=aes256-sha1-modp1024,aes128-sha1-modp1024,3des-sha1-modp1024!
    esp=aes256-sha1,aes128-sha1,3des-sha1!
IPSECCONF

# Replace SERVER_IP placeholder
sed -i "s/SERVER_IP/$VPN_SERVER_IP/g" /etc/ipsec.conf

# --- Configure IPsec secrets ---
echo ""
echo "[5/8] Configuring credentials..."

cat > /etc/ipsec.secrets << SECRETS
: RSA "server-key.pem"
: PSK "$VPN_IPSEC_PSK"
$VPN_USER : EAP "$VPN_PASSWORD"
$VPN_USER : XAUTH "$VPN_PASSWORD"
SECRETS

chmod 600 /etc/ipsec.secrets

# --- Configure xl2tpd ---
echo ""
echo "[6/8] Configuring xl2tpd (L2TP)..."

cat > /etc/xl2tpd/xl2tpd.conf << 'XL2TPD'
[global]
port = 1701

[lns default]
ip range = 10.10.20.10-10.10.20.250
local ip = 10.10.20.1
require chap = yes
refuse pap = yes
require authentication = yes
name = l2tpd
pppoptfile = /etc/ppp/options.xl2tpd
length bit = yes
XL2TPD

cat > /etc/ppp/options.xl2tpd << 'PPPOPTS'
ipcp-accept-local
ipcp-accept-remote
require-mschap-v2
ms-dns 8.8.8.8
ms-dns 8.8.4.4
noccp
auth
hide-password
idle 1800
mtu 1410
mru 1410
nodefaultroute
debug
proxyarp
connect-delay 5000
PPPOPTS

# L2TP PPP credentials
cat > /etc/ppp/chap-secrets << CHAP
# user    server    password    IP
$VPN_USER    l2tpd    $VPN_PASSWORD    *
CHAP

chmod 600 /etc/ppp/chap-secrets

# --- Configure firewall and networking ---
echo ""
echo "[7/8] Configuring firewall and IP forwarding..."

# Enable IP forwarding
cat > /etc/sysctl.d/99-vpn.conf << 'SYSCTL'
net.ipv4.ip_forward = 1
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.conf.default.accept_redirects = 0
net.ipv4.conf.default.send_redirects = 0
net.ipv4.conf.all.rp_filter = 0
net.ipv4.conf.default.rp_filter = 0
SYSCTL

sysctl -p /etc/sysctl.d/99-vpn.conf

# Detect primary network interface
PRIMARY_IF=$(ip -4 route ls | grep default | grep -Po '(?<=dev )(\S+)' | head -1)
echo "Primary network interface: $PRIMARY_IF"

# Configure iptables
iptables -F
iptables -t nat -F

# Default policies
iptables -P INPUT ACCEPT
iptables -P FORWARD ACCEPT
iptables -P OUTPUT ACCEPT

# Allow established connections
iptables -A INPUT -m state --state ESTABLISHED,RELATED -j ACCEPT

# Allow SSH
iptables -A INPUT -p tcp --dport 22 -j ACCEPT

# Allow loopback
iptables -A INPUT -i lo -j ACCEPT

# Allow IPsec/IKE
iptables -A INPUT -p udp --dport 500 -j ACCEPT
iptables -A INPUT -p udp --dport 4500 -j ACCEPT

# Allow L2TP
iptables -A INPUT -p udp --dport 1701 -j ACCEPT

# Allow ESP protocol
iptables -A INPUT -p esp -j ACCEPT
iptables -A INPUT -p ah -j ACCEPT

# Forward VPN traffic
iptables -A FORWARD -m state --state ESTABLISHED,RELATED -j ACCEPT
iptables -A FORWARD -s 10.10.10.0/24 -j ACCEPT
iptables -A FORWARD -s 10.10.20.0/24 -j ACCEPT

# NAT for VPN clients
iptables -t nat -A POSTROUTING -s 10.10.10.0/24 -o "$PRIMARY_IF" -j MASQUERADE
iptables -t nat -A POSTROUTING -s 10.10.20.0/24 -o "$PRIMARY_IF" -j MASQUERADE

# Save iptables rules
netfilter-persistent save

# --- Start services ---
echo ""
echo "[8/8] Starting VPN services..."

systemctl enable strongswan-starter 2>/dev/null || systemctl enable strongswan 2>/dev/null || true
systemctl enable xl2tpd

systemctl restart strongswan-starter 2>/dev/null || systemctl restart strongswan 2>/dev/null || ipsec restart
systemctl restart xl2tpd

# Wait a moment and check status
sleep 2
echo ""
echo "========================================"
echo " VPN Server Setup Complete!"
echo "========================================"
echo ""
echo "--- Service Status ---"
ipsec statusall | head -20
echo ""
systemctl status xl2tpd --no-pager | head -10
echo ""
echo "========================================"
echo " CONNECTION DETAILS"
echo "========================================"
echo ""
echo " Server IP:        $VPN_SERVER_IP"
echo " Server Hostname:  $VPN_SERVER_HOSTNAME"
echo ""
echo " --- IKEv2 ---"
echo " Type:             IKEv2"
echo " Server:           $VPN_SERVER_IP"
echo " Username:         $VPN_USER"
echo " Password:         $VPN_PASSWORD"
echo " (Import CA cert from: /etc/ipsec.d/cacerts/ca-cert.pem)"
echo ""
echo " --- L2TP/IPsec ---"
echo " Type:             L2TP/IPsec PSK"
echo " Server:           $VPN_SERVER_IP"
echo " Username:         $VPN_USER"
echo " Password:         $VPN_PASSWORD"
echo " Pre-Shared Key:   $VPN_IPSEC_PSK"
echo ""
echo "========================================"
echo ""
echo "To download CA certificate for IKEv2:"
echo "  scp root@$VPN_SERVER_IP:/etc/ipsec.d/cacerts/ca-cert.pem ."
echo ""
echo "To add more users, run:"
echo "  bash /root/vpn-add-user.sh <username> <password>"
echo ""

# --- Create helper script to add users ---
cat > /root/vpn-add-user.sh << 'ADDUSER'
#!/bin/bash
if [ $# -ne 2 ]; then
    echo "Usage: $0 <username> <password>"
    exit 1
fi
NEW_USER=$1
NEW_PASS=$2

# Add to ipsec.secrets (for IKEv2)
echo "$NEW_USER : EAP \"$NEW_PASS\"" >> /etc/ipsec.secrets
echo "$NEW_USER : XAUTH \"$NEW_PASS\"" >> /etc/ipsec.secrets

# Add to chap-secrets (for L2TP)
echo "$NEW_USER    l2tpd    $NEW_PASS    *" >> /etc/ppp/chap-secrets

# Reload
ipsec rereadsecrets
echo "User '$NEW_USER' added successfully for both IKEv2 and L2TP."
ADDUSER
chmod +x /root/vpn-add-user.sh

echo "Done! Your VPN server is ready."

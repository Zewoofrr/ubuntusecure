#!/bin/bash
################################################################################
# Script de sécurisation rapide Ubuntu - Pré-livraison client
# Usage: bash quick-secure.sh
################################################################################

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

clear
echo -e "${BLUE}"
cat << "EOF"
╔════════════════════════════════════════╗
║   🛡️  SÉCURISATION RAPIDE UBUNTU      ║
║      Prêt pour livraison client       ║
╚════════════════════════════════════════╝
EOF
echo -e "${NC}"

# Vérification root
if [ "$EUID" -ne 0 ]; then 
    echo -e "${RED}❌ Erreur: Ce script doit être exécuté en root${NC}"
    exit 1
fi

# Configuration
echo -e "${YELLOW}=== CONFIGURATION ===${NC}"
read -p "Nouveau hostname (ex: client-web01): " HOSTNAME_NEW
read -p "Port SSH (défaut 22): " SSH_PORT
SSH_PORT=${SSH_PORT:-22}

echo ""
echo -e "${GREEN}✓ Hostname: ${HOSTNAME_NEW}${NC}"
echo -e "${GREEN}✓ SSH Port: ${SSH_PORT}${NC}"
echo ""
read -p "Continuer? (y/n) " -n 1 -r
echo
[[ ! $REPLY =~ ^[Yy]$ ]] && exit 1

echo ""
echo -e "${BLUE}🚀 Démarrage de la sécurisation...${NC}"
echo ""

# 1. Mise à jour
echo -e "${GREEN}[1/9]${NC} Mise à jour système..."
apt update >/dev/null 2>&1
DEBIAN_FRONTEND=noninteractive apt upgrade -y >/dev/null 2>&1
apt autoremove -y >/dev/null 2>&1

# 2. Hostname
if [ ! -z "$HOSTNAME_NEW" ]; then
    echo -e "${GREEN}[2/9]${NC} Configuration hostname: $HOSTNAME_NEW"
    hostnamectl set-hostname "$HOSTNAME_NEW"
    sed -i '/127.0.1.1/d' /etc/hosts
    echo "127.0.1.1 $HOSTNAME_NEW" >> /etc/hosts
fi

# 3. Installation paquets
echo -e "${GREEN}[3/9]${NC} Installation paquets sécurité..."
DEBIAN_FRONTEND=noninteractive apt install -y \
    fail2ban \
    ufw \
    iptables-persistent \
    unattended-upgrades \
    curl \
    vim \
    htop \
    net-tools >/dev/null 2>&1

# 4. Configuration UFW
echo -e "${GREEN}[4/9]${NC} Configuration pare-feu..."
ufw --force reset >/dev/null 2>&1
ufw default deny incoming >/dev/null 2>&1
ufw default allow outgoing >/dev/null 2>&1
ufw allow $SSH_PORT/tcp comment 'SSH' >/dev/null 2>&1
ufw allow 80/tcp comment 'HTTP' >/dev/null 2>&1
ufw allow 443/tcp comment 'HTTPS' >/dev/null 2>&1
echo "y" | ufw enable >/dev/null 2>&1

# 5. SSH sécurisé
echo -e "${GREEN}[5/9]${NC} Sécurisation SSH..."
cp /etc/ssh/sshd_config /etc/ssh/sshd_config.backup

cat > /etc/ssh/sshd_config.d/99-security.conf <<EOF
Port $SSH_PORT
PermitRootLogin yes
PasswordAuthentication yes
PubkeyAuthentication yes
MaxAuthTries 3
MaxSessions 5
ClientAliveInterval 300
ClientAliveCountMax 2
LoginGraceTime 30
X11Forwarding no
PermitEmptyPasswords no
EOF

# 6. Fail2Ban
echo -e "${GREEN}[6/9]${NC} Configuration Fail2Ban..."
cat > /etc/fail2ban/jail.local <<EOF
[DEFAULT]
bantime  = 3600
findtime = 600
maxretry = 3
backend = systemd

[sshd]
enabled = true
port    = $SSH_PORT
logpath = %(sshd_log)s
backend = systemd
maxretry = 3
EOF

systemctl enable fail2ban >/dev/null 2>&1
systemctl restart fail2ban >/dev/null 2>&1

# 7. Anti-DDoS iptables
echo -e "${GREEN}[7/9]${NC} Protection anti-DDoS..."
cat > /usr/local/bin/iptables-protection.sh <<'EOF'
#!/bin/bash
iptables -A INPUT -p tcp --syn -m limit --limit 2/s --limit-burst 3 -j ACCEPT
iptables -A INPUT -p tcp --syn -j DROP
iptables -A INPUT -p tcp --tcp-flags ALL NONE -j DROP
iptables -A INPUT -p tcp --tcp-flags ALL ALL -j DROP
iptables -A INPUT -p icmp --icmp-type echo-request -m limit --limit 1/s -j ACCEPT
iptables -A INPUT -p icmp --icmp-type echo-request -j DROP
iptables -A INPUT -m state --state INVALID -j DROP
iptables -A INPUT -m state --state ESTABLISHED,RELATED -j ACCEPT
EOF

sed -i "s/22/$SSH_PORT/g" /usr/local/bin/iptables-protection.sh
chmod +x /usr/local/bin/iptables-protection.sh
/usr/local/bin/iptables-protection.sh
iptables-save > /etc/iptables/rules.v4

# 8. Mises à jour auto
echo -e "${GREEN}[8/9]${NC} Mises à jour automatiques..."
cat > /etc/apt/apt.conf.d/50unattended-upgrades <<EOF
Unattended-Upgrade::Allowed-Origins {
    "\${distro_id}:\${distro_codename}-security";
};
Unattended-Upgrade::AutoFixInterruptedDpkg "true";
Unattended-Upgrade::MinimalSteps "true";
Unattended-Upgrade::Remove-Unused-Kernel-Packages "true";
Unattended-Upgrade::Remove-Unused-Dependencies "true";
Unattended-Upgrade::Automatic-Reboot "false";
EOF

cat > /etc/apt/apt.conf.d/20auto-upgrades <<EOF
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
EOF

# 9. Sysctl hardening
echo -e "${GREEN}[9/9]${NC} Durcissement noyau..."
cat >> /etc/sysctl.conf <<EOF

# Security hardening
net.ipv4.conf.all.rp_filter = 1
net.ipv4.icmp_echo_ignore_broadcasts = 1
net.ipv4.conf.all.accept_source_route = 0
net.ipv4.tcp_syncookies = 1
net.ipv4.tcp_max_syn_backlog = 2048
net.ipv4.conf.all.log_martians = 1
net.ipv4.conf.all.accept_redirects = 0
kernel.dmesg_restrict = 1
EOF

sysctl -p >/dev/null 2>&1

# MOTD
cat > /etc/update-motd.d/99-custom <<'EOF'
#!/bin/bash
echo ""
echo "╔════════════════════════════════════════╗"
echo "║     🛡️  SERVEUR SÉCURISÉ CLIENT       ║"
echo "╚════════════════════════════════════════╝"
echo ""
echo "Hostname : $(hostname)"
echo "IP       : $(hostname -I | awk '{print $1}')"
echo "Uptime   : $(uptime -p)"
echo ""
echo "IPs ban  : $(fail2ban-client status sshd 2>/dev/null | grep 'Currently banned' | awk '{print $4}' || echo 0)"
echo ""
EOF
chmod +x /etc/update-motd.d/99-custom

# Redémarrer SSH
systemctl restart sshd

# Info système
SERVER_IP=$(hostname -I | awk '{print $1}')

# Créer fichier info
cat > /root/server-info.txt <<EOF
╔═══════════════════════════════════════════╗
║     INFORMATIONS SERVEUR SÉCURISÉ         ║
╚═══════════════════════════════════════════╝

Hostname     : $HOSTNAME_NEW
IP           : $SERVER_IP
SSH Port     : $SSH_PORT
Date sécur.  : $(date)

CONNEXION:
----------
ssh root@$SERVER_IP -p $SSH_PORT

SÉCURITÉ ACTIVE:
----------------
✅ Fail2Ban (SSH)
✅ UFW Firewall
✅ Anti-DDoS iptables
✅ Mises à jour auto
✅ SSH sécurisé
✅ Kernel hardening

COMMANDES UTILES:
-----------------
fail2ban-client status sshd
ufw status
systemctl status fail2ban
journalctl -u fail2ban -f

DÉBANNIR UNE IP:
----------------
fail2ban-client set sshd unbanip IP_ADDRESS

À FAIRE APRÈS LIVRAISON:
-------------------------
1. Changer le mot de passe root
2. Créer un utilisateur non-root
3. Configurer les clés SSH
4. (Optionnel) Désactiver PasswordAuthentication

EOF

# Résumé
clear
echo -e "${GREEN}"
cat << "EOF"
╔═══════════════════════════════════════════╗
║   ✅  SÉCURISATION TERMINÉE !             ║
╚═══════════════════════════════════════════╝
EOF
echo -e "${NC}"
echo ""
echo -e "${BLUE}═══ RÉSUMÉ ═══${NC}"
echo ""
echo -e "  ${GREEN}✓${NC} Hostname      : ${HOSTNAME_NEW}"
echo -e "  ${GREEN}✓${NC} IP            : ${SERVER_IP}"
echo -e "  ${GREEN}✓${NC} SSH Port      : ${SSH_PORT}"
echo -e "  ${GREEN}✓${NC} Fail2Ban      : Actif"
echo -e "  ${GREEN}✓${NC} Pare-feu      : Actif"
echo -e "  ${GREEN}✓${NC} Anti-DDoS     : Actif"
echo -e "  ${GREEN}✓${NC} Updates auto  : Actif"
echo ""
echo -e "${YELLOW}⚠️  IMPORTANT:${NC}"
echo -e "  • Port SSH: ${RED}$SSH_PORT${NC}"
echo -e "  • Testez SSH dans une nouvelle session AVANT de fermer celle-ci"
echo -e "  • Info sauvegardée: ${BLUE}/root/server-info.txt${NC}"
echo ""
echo -e "${GREEN}Commandes rapides:${NC}"
echo -e "  ${BLUE}fail2ban-client status sshd${NC}  - Voir les bans"
echo -e "  ${BLUE}ufw status${NC}                  - Statut pare-feu"
echo -e "  ${BLUE}cat /root/server-info.txt${NC}  - Voir les infos"
echo ""
echo -e "${GREEN}🎉 Serveur prêt pour livraison !${NC}"
echo ""
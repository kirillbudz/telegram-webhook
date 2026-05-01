#!/usr/bin/env bash
# Установка SOCKS5-прокси (Dante) на сервер с AmneziaWG.
# Запускать от root:   bash setup-socks5.sh
# Или одной строкой:    curl -fsSL <url> | sudo bash

set -euo pipefail

### ---- НАСТРОЙКИ (меняйте при необходимости) -------------------------------
SOCKS_PORT="${SOCKS_PORT:-1080}"
SOCKS_USER="${SOCKS_USER:-proxyuser}"
# head -c closes the pipe early, which kills tr with SIGPIPE; with pipefail+set -e
# that would abort the script in a command substitution. Generate without a pipe.
if [[ -z "${SOCKS_PASS:-}" ]]; then
    SOCKS_PASS="$(openssl rand -hex 8 2>/dev/null || date +%s%N | sha256sum | head -c 16)"
fi
### --------------------------------------------------------------------------

if [[ $EUID -ne 0 ]]; then
    echo "Запустите скрипт от root (sudo bash $0)" >&2
    exit 1
fi

echo "[*] Обновление списков пакетов..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -y

echo "[*] Установка dante-server..."
apt-get install -y dante-server ufw curl

# Определяем основной внешний сетевой интерфейс (тот, через который идёт маршрут
# по умолчанию). Это НЕ интерфейс WireGuard/AmneziaWG — мы хотим, чтобы трафик
# прокси уходил через публичный IP сервера, а не через VPN-туннель.
EXT_IF="$(ip -4 route show default | awk '/default/ {print $5; exit}')"
if [[ -z "$EXT_IF" ]]; then
    echo "[!] Не удалось определить внешний интерфейс." >&2
    exit 1
fi
echo "[*] Внешний интерфейс: $EXT_IF"

echo "[*] Создание системного пользователя $SOCKS_USER для авторизации..."
if ! id "$SOCKS_USER" &>/dev/null; then
    useradd -r -s /usr/sbin/nologin "$SOCKS_USER"
fi
echo "${SOCKS_USER}:${SOCKS_PASS}" | chpasswd

echo "[*] Запись конфигурации /etc/danted.conf..."
cat >/etc/danted.conf <<EOF
# Dante SOCKS5 server
logoutput: syslog /var/log/danted.log
internal: 0.0.0.0 port = ${SOCKS_PORT}
external: ${EXT_IF}

socksmethod: username
user.privileged: root
user.unprivileged: nobody

client pass {
    from: 0.0.0.0/0 to: 0.0.0.0/0
    log: connect disconnect error
}

socks pass {
    from: 0.0.0.0/0 to: 0.0.0.0/0
    command: connect udpassociate
    log: connect disconnect error
    socksmethod: username
}

socks block {
    from: 0.0.0.0/0 to: 0.0.0.0/0
    log: connect error
}
EOF

echo "[*] Открытие порта $SOCKS_PORT/tcp в фаерволе..."
if command -v ufw >/dev/null 2>&1; then
    ufw allow "${SOCKS_PORT}/tcp" || true
fi
# iptables на всякий случай (если ufw неактивен)
iptables -C INPUT -p tcp --dport "${SOCKS_PORT}" -j ACCEPT 2>/dev/null \
    || iptables -I INPUT -p tcp --dport "${SOCKS_PORT}" -j ACCEPT

echo "[*] Включение и запуск danted..."
systemctl enable danted
systemctl restart danted

sleep 2
if ! systemctl is-active --quiet danted; then
    echo "[!] Сервис danted не запустился. Логи:" >&2
    journalctl -u danted -n 50 --no-pager >&2 || true
    exit 1
fi

PUBLIC_IP="$(curl -4 -s --max-time 5 https://api.ipify.org || echo "<IP_сервера>")"

cat <<EOF

=============================================================
  SOCKS5-прокси успешно установлен и запущен
=============================================================
  Адрес:    ${PUBLIC_IP}
  Порт:     ${SOCKS_PORT}
  Логин:    ${SOCKS_USER}
  Пароль:   ${SOCKS_PASS}
  Протокол: SOCKS5 (с авторизацией user/pass)
=============================================================

Проверка с клиентской машины:
  curl -x socks5h://${SOCKS_USER}:${SOCKS_PASS}@${PUBLIC_IP}:${SOCKS_PORT} https://api.ipify.org

Логи сервера:
  journalctl -u danted -f
EOF

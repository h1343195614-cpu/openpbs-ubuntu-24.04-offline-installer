#!/usr/bin/env bash
set -Eeuo pipefail

if [[ ${EUID} -eq 0 ]]; then
  echo "请使用普通用户运行，不要直接使用 sudo 运行本脚本。" >&2
  exit 1
fi

PBS_HOST="$(hostname -s)"
PBS_IP="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for (i=1; i<=NF; i++) if ($i=="src") {print $(i+1); exit}}')"
if [[ -z ${PBS_IP} ]]; then
  PBS_IP="$(hostname -I | awk '{print $1}')"
fi
if [[ ! ${PBS_IP} =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
  echo "无法检测本机真实 IPv4 地址。" >&2
  exit 1
fi

tmp="$(mktemp)"
trap 'rm -f "${tmp}"' EXIT
awk -v host="${PBS_HOST}" -v ip="${PBS_IP}" '
BEGIN { localhost_found=0 }
/^[[:space:]]*#/ || NF == 0 { print; next }
{
  has_host=0
  for (i=2; i<=NF; i++) if ($i == host) has_host=1
  if (!has_host) {
    for (i=2; i<=NF; i++) if ($i == "localhost") localhost_found=1
    print
  }
}
END {
  if (!localhost_found) print "127.0.0.1\tlocalhost"
  print ip "\t" host
}
' /etc/hosts >"${tmp}"

sudo cp -a /etc/hosts "/etc/hosts.before-openpbs-ip-$(date +%Y%m%d-%H%M%S)"
sudo install -o root -g root -m 644 "${tmp}" /etc/hosts

echo "主机名 ${PBS_HOST} 已绑定到 ${PBS_IP}："
getent ahostsv4 "${PBS_HOST}"

sudo systemctl restart pbs
sleep 5
/opt/pbs/bin/qstat -Bf >/dev/null
/opt/pbs/bin/pbsnodes -a
echo "PBS IP 更新完成。"

#!/usr/bin/env bash
set -Eeuo pipefail

trap 'echo "安装在第 ${LINENO} 行失败，请保留终端完整输出。" >&2' ERR

if [[ ${EUID} -eq 0 ]]; then
  echo "请使用普通用户运行本脚本，不要使用 sudo 直接运行。" >&2
  exit 1
fi

if [[ ! -r /etc/os-release ]]; then
  echo "无法识别操作系统。" >&2
  exit 1
fi

source /etc/os-release
if [[ ${ID:-} != "ubuntu" || ${VERSION_ID:-} != "24.04" ]]; then
  echo "本脚本仅用于 Ubuntu 24.04，当前系统是 ${PRETTY_NAME:-未知系统}。" >&2
  exit 1
fi

PBS_VERSION="23.06.06"
PBS_HOST="$(hostname -s)"
SRC_DIR="${HOME}/openpbs-${PBS_VERSION}"
SOURCE_ARCHIVE="${HOME}/openpbs-${PBS_VERSION}-source.tar.gz"

if [[ ! ${PBS_HOST} =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]]; then
  echo "主机名 ${PBS_HOST} 不符合要求，请先设置一个只含字母、数字、点或短横线的主机名。" >&2
  exit 1
fi

echo "OpenPBS ${PBS_VERSION} 单节点安装"
echo "PBS 主机名：${PBS_HOST}"
sudo -v

PBS_IP="$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for (i=1; i<=NF; i++) if ($i=="src") {print $(i+1); exit}}')"
if [[ -z ${PBS_IP} ]]; then
  PBS_IP="$(hostname -I | awk '{print $1}')"
fi
if [[ ! ${PBS_IP} =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
  echo "无法检测本机真实 IPv4 地址，请先配置网卡和默认路由。" >&2
  exit 1
fi
echo "PBS IPv4：${PBS_IP}"

# OpenPBS 23.06.06 不接受主机名仅解析到 127.0.1.1，必须使用真实网卡 IPv4。
HOSTS_TMP="$(mktemp)"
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
' /etc/hosts >"${HOSTS_TMP}"
sudo cp -an /etc/hosts /etc/hosts.before-openpbs
sudo install -o root -g root -m 644 "${HOSTS_TMP}" /etc/hosts
rm -f "${HOSTS_TMP}"

if ! getent ahostsv4 "${PBS_HOST}" | awk '{print $1}' | grep -Fxq "${PBS_IP}"; then
  echo "主机名 ${PBS_HOST} 没有正确解析到 ${PBS_IP}。" >&2
  exit 1
fi

echo "[1/8] 安装系统依赖"
sudo apt update
sudo DEBIAN_FRONTEND=noninteractive apt install -y \
  build-essential gcc g++ make git ca-certificates pkg-config \
  autoconf automake libtool bison flex \
  libhwloc-dev libx11-dev libxt-dev libxext-dev libxft-dev \
  libedit-dev libical-dev libncurses-dev libexpat1-dev libssl-dev \
  libnuma-dev libsystemd-dev libudev-dev libpciaccess-dev libcjson-dev \
  postgresql-16 postgresql-client-16 postgresql-contrib \
  postgresql-server-dev-16 libpq-dev \
  python3 python3-dev perl tcl-dev tk-dev swig \
  sendmail-bin sudo xauth

echo "[2/8] 准备 OpenPBS 固定版本源码"
if [[ -d ${SRC_DIR} ]]; then
  if [[ -f ${SRC_DIR}/autogen.sh && -f ${SRC_DIR}/configure.ac ]]; then
    echo "检测到已有 OpenPBS 源码，直接使用：${SRC_DIR}"
  else
    echo "目录已存在，但不是有效的 OpenPBS 源码：${SRC_DIR}" >&2
    echo "目录中必须包含 autogen.sh 和 configure.ac。" >&2
    exit 1
  fi
elif [[ -e ${SRC_DIR} ]]; then
  echo "路径已存在但不是目录：${SRC_DIR}" >&2
  exit 1
elif [[ -f ${SOURCE_ARCHIVE} ]]; then
  echo "检测到离线源码包：${SOURCE_ARCHIVE}"
  if [[ -f ${SOURCE_ARCHIVE}.sha256 ]]; then
    (cd "${HOME}" && sha256sum -c "$(basename "${SOURCE_ARCHIVE}").sha256")
  fi
  tar -xzf "${SOURCE_ARCHIVE}" -C "${HOME}"
  if [[ ! -f ${SRC_DIR}/autogen.sh || ! -f ${SRC_DIR}/configure.ac ]]; then
    echo "离线包解压后没有得到有效源码目录：${SRC_DIR}" >&2
    exit 1
  fi
else
  echo "未找到已有源码目录或离线包，开始从 GitHub 下载。"
  git clone --branch "v${PBS_VERSION}" --depth 1 \
    https://github.com/openpbs/openpbs.git "${SRC_DIR}"
fi

echo "[3/8] 配置和编译"
cd "${SRC_DIR}"

# v23.06.06 使用已被 Python 3.12 移除的 eval.h；Python.h 是上游采用的兼容写法。
PYTHON_SOURCE="src/lib/Libpython/pbs_python_external.c"
if grep -q '#include <eval.h>' "${PYTHON_SOURCE}"; then
  sed -i 's|#include <eval.h>|#include <Python.h>|' "${PYTHON_SOURCE}"
  echo "已应用 Python 3.12 头文件兼容补丁。"
fi

./autogen.sh
./configure --prefix=/opt/pbs CPPFLAGS="-I$(pg_config --includedir)"
make

echo "[4/8] 安装程序"
sudo make install

echo "[5/8] 应用 PostgreSQL 16 兼容设置"
PG_MAJOR="$(pg_config --version | awk '{split($2,v,"."); print v[1]}')"
PG_FULL="$(pg_config --version | awk '{print $2}')"
sudo mkdir -p "/usr/pgsql-${PG_FULL}"
sudo ln -sfnT "/usr/lib/postgresql/${PG_MAJOR}/lib" "/usr/pgsql-${PG_FULL}/lib"
sudo ln -sfnT "/usr/share/postgresql/${PG_MAJOR}" "/usr/pgsql-${PG_FULL}/share"
if [[ ! -e /usr/lib/postgresql/${PG_MAJOR}/bin/pg_resetxlog ]]; then
  sudo ln -s pg_resetwal "/usr/lib/postgresql/${PG_MAJOR}/bin/pg_resetxlog"
fi
sudo sed -i '1s|^#!.*|#!/bin/bash|' /opt/pbs/libexec/pbs_db_utility
sudo chmod 4755 /opt/pbs/sbin/pbs_iff /opt/pbs/sbin/pbs_rcp

echo "[6/8] 生成 PBS 配置"
sudo /opt/pbs/libexec/pbs_postinstall
sudo tee /etc/pbs.conf >/dev/null <<EOF
PBS_SERVER=${PBS_HOST}
PBS_START_SERVER=1
PBS_START_SCHED=1
PBS_START_COMM=1
PBS_START_MOM=1
PBS_EXEC=/opt/pbs
PBS_HOME=/var/spool/pbs
PBS_CORE_LIMIT=unlimited
PBS_SCP=/usr/bin/scp
EOF

echo "[7/8] 启动 PBS 服务"
sudo systemctl daemon-reload
sudo systemctl enable pbs
sudo systemctl restart pbs

PBS_READY=0
for _ in $(seq 1 60); do
  if /opt/pbs/bin/qstat -Bf >/dev/null 2>&1; then
    PBS_READY=1
    break
  fi
  sleep 2
done

if [[ ${PBS_READY} -ne 1 ]]; then
  echo "PBS 在 120 秒内没有就绪。下面显示服务状态：" >&2
  sudo systemctl status pbs --no-pager -l || true
  exit 1
fi

if ! /opt/pbs/bin/pbsnodes "${PBS_HOST}" >/dev/null 2>&1; then
  sudo /opt/pbs/bin/qmgr -c "create node ${PBS_HOST}"
fi
sudo /opt/pbs/bin/qmgr -c "set server flatuid = True"

# 新节点刚创建时，MOM 需要几秒钟上报 CPU；过早提交会被调度器记成 ncpus=0。
NODE_READY=0
for _ in $(seq 1 60); do
  NODE_INFO="$(/opt/pbs/bin/pbsnodes -av "${PBS_HOST}" 2>/dev/null || true)"
  NODE_STATE="$(awk -F= '/^[[:space:]]*state =/{gsub(/[[:space:]]/, "", $2); print $2; exit}' <<<"${NODE_INFO}")"
  NODE_NCPUS="$(awk -F= '/resources_available.ncpus =/{gsub(/[[:space:]]/, "", $2); print $2; exit}' <<<"${NODE_INFO}")"
  if [[ ${NODE_STATE} == "free" && ${NODE_NCPUS:-0} =~ ^[0-9]+$ && ${NODE_NCPUS:-0} -gt 0 ]]; then
    NODE_READY=1
    break
  fi
  sleep 2
done

if [[ ${NODE_READY} -ne 1 ]]; then
  echo "节点在 120 秒内没有变为 free 或没有上报 CPU。" >&2
  /opt/pbs/bin/pbsnodes -av "${PBS_HOST}" || true
  exit 1
fi
echo "节点已就绪：state=${NODE_STATE}, ncpus=${NODE_NCPUS}"

echo "[8/8] 提交测试作业"
cd "${HOME}"
rm -f "${HOME}"/pbs_test.o* "${HOME}"/pbs_test.e*
JOB_ID="$(printf 'hostname\nnproc\nid\nsleep 5\n' | \
  /opt/pbs/bin/qsub -N pbs_test -l select=1:ncpus=1)"
echo "测试作业 ID：${JOB_ID}"
/opt/pbs/bin/qstat -a || true

# 强制开始一个使用最新节点资源的调度周期，避免首次启动等待默认的 600 秒。
sudo /opt/pbs/bin/qmgr -c "set server scheduling = False"
sudo /opt/pbs/bin/qmgr -c "set server scheduling = True"

JOB_NUM="${JOB_ID%%.*}"
for _ in $(seq 1 60); do
  [[ -f ${HOME}/pbs_test.o${JOB_NUM} ]] && break
  sleep 2
done

if [[ -f ${HOME}/pbs_test.o${JOB_NUM} ]]; then
  echo "测试作业输出："
  cat "${HOME}/pbs_test.o${JOB_NUM}"
else
  echo "测试作业在 120 秒内没有生成输出。" >&2
  /opt/pbs/bin/qstat -f "${JOB_ID}" || true
  exit 1
fi

if [[ -s ${HOME}/pbs_test.e${JOB_NUM} ]]; then
  echo "测试作业产生了错误输出：" >&2
  cat "${HOME}/pbs_test.e${JOB_NUM}" >&2
  exit 1
fi

echo
echo "安装完成。新终端可直接使用 PBS 命令；当前终端请执行："
echo "source /etc/profile.d/pbs.sh"

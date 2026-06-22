# Ubuntu 24.04.3 单节点安装 OpenPBS 23.06.06

本文适用于一台 Ubuntu 24.04.3 服务器同时运行 PBS Server、Scheduler、Comm 和 MOM。命令以普通用户执行，需要时会提示输入 `sudo` 密码。

> 本教程固定安装 OpenPBS `v23.06.06`，不使用持续变化的 `master` 分支。主流程按全新系统设计。已有 PBS 作业或配置的机器不要直接重装。

## 一、最快安装方法

把以下文件上传到 Ubuntu 用户的家目录：

```text
install-openpbs-23.06.06.sh
openpbs-23.06.06-source.tar.gz
openpbs-23.06.06-source.tar.gz.sha256
```

然后执行：

```bash
cd ~
chmod +x install-openpbs-23.06.06.sh
./install-openpbs-23.06.06.sh
```

脚本会优先使用已经解压的 `/home/ubuntu/openpbs-23.06.06`；目录不存在时会自动校验并解压离线包；两者都不存在时才从 GitHub 下载。编译耗时取决于机器性能。脚本结束时如果出现作业 ID，并能显示测试作业输出，安装就完成了。

下面是完整的人工安装步骤。自动脚本和这些步骤执行的是同一套操作。

## 二、确认系统和主机名

```bash
cat /etc/os-release | grep PRETTY_NAME
hostname -s
getent ahostsv4 "$(hostname -s)"
```

主机名必须解析到当前网卡的真实 IPv4，不能只解析到 `127.0.1.1`。OpenPBS 23.06.06 会拒绝回环地址，并报 `Could not find any usable IP address for host`。自动安装脚本会检测真实 IPv4、清理旧的同名记录并自动修改 `/etc/hosts`。

典型 `/etc/hosts` 内容如下，其中 IP 和主机名要以本机实际结果为准：

```text
127.0.0.1 localhost
192.168.131.129 ubuntu
```

安装前可以这样确认真实 IP：

```bash
ip -4 route get 1.1.1.1
hostname -s
getent ahostsv4 "$(hostname -s)"
```

最后一条输出的 IP 必须与第一条中的 `src` 地址一致。

## 三、安装全部依赖

整块复制执行：

```bash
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
```

这些依赖已经包含此前逐个缺失的 `python3-config`、`histedit.h`、`libical/ical.h`、SWIG、Tcl/Tk 和 `cjson/cJSON.h`。

## 四、下载固定版本源码

```bash
cd ~
git clone --branch v23.06.06 --depth 1 \
  https://github.com/openpbs/openpbs.git openpbs-23.06.06
cd ~/openpbs-23.06.06
```

如果使用自动安装脚本：目录不存在时脚本会下载固定版本；目录已经存在，并且其中包含 `autogen.sh` 和 `configure.ac` 时，脚本会直接使用已有源码继续安装，不会再次下载或覆盖源码。

## 五、配置、编译和安装

```bash
cd ~/openpbs-23.06.06

sed -i 's|#include <eval.h>|#include <Python.h>|' \
  src/lib/Libpython/pbs_python_external.c

./autogen.sh
./configure --prefix=/opt/pbs CPPFLAGS="-I$(pg_config --includedir)"
make
sudo make install
```

第一条 `sed` 是 Ubuntu 24.04/Python 3.12 必需的源码兼容补丁。否则编译会在 `pbs_python_external.c` 报错：

```text
fatal error: eval.h: No such file or directory
```

`make` 可能运行较长时间。最后出现多层 `Leaving directory` 且返回命令提示符，不代表报错；只要中间没有 `error` 且命令退出成功即可。

## 六、执行 Ubuntu 24.04/PostgreSQL 16 兼容处理

OpenPBS 23.06.06 会按其他 Linux 发行版的 PostgreSQL 路径查找文件，并仍会查找旧命令 `pg_resetxlog`。下面的命令根据实际 PostgreSQL 版本自动创建兼容链接：

```bash
PG_MAJOR="$(pg_config --version | awk '{split($2,v,"."); print v[1]}')"
PG_FULL="$(pg_config --version | awk '{print $2}')"

sudo mkdir -p "/usr/pgsql-${PG_FULL}"
sudo ln -sfnT "/usr/lib/postgresql/${PG_MAJOR}/lib" "/usr/pgsql-${PG_FULL}/lib"
sudo ln -sfnT "/usr/share/postgresql/${PG_MAJOR}" "/usr/pgsql-${PG_FULL}/share"

if [ ! -e "/usr/lib/postgresql/${PG_MAJOR}/bin/pg_resetxlog" ]; then
  sudo ln -s pg_resetwal "/usr/lib/postgresql/${PG_MAJOR}/bin/pg_resetxlog"
fi

sudo sed -i '1s|^#!.*|#!/bin/bash|' /opt/pbs/libexec/pbs_db_utility
sudo chmod 4755 /opt/pbs/sbin/pbs_iff /opt/pbs/sbin/pbs_rcp
```

不要手工写死 `/usr/pgsql-16.6` 或 `/usr/pgsql-16.14`。`PG_FULL` 会自动取得机器当前的完整版本。

## 七、生成并写入 PBS 配置

```bash
sudo /opt/pbs/libexec/pbs_postinstall

PBS_HOST="$(hostname -s)"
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
```

`pbs_postinstall` 中出现下面这条信息通常可以忽略，后续 systemd 仍会正确启用服务：

```text
update-rc.d: error: no runlevel symlinks to modify, aborting!
```

## 八、启动服务

```bash
sudo systemctl daemon-reload
sudo systemctl enable pbs
sudo systemctl restart pbs
sudo systemctl status pbs --no-pager
```

第一次启动需要初始化 PBS 数据库，可能等待 1 分钟左右。成功时应看到：

```text
Active: active (running)
```

并且进程中包含 `pbs_comm`、`pbs_mom`、`pbs_sched`、`pbs_ds_monitor` 和 `pbs_server.bin`。

## 九、配置命令环境和计算节点

当前终端先执行：

```bash
source /etc/profile.d/pbs.sh
```

注意必须使用 `source`，不要执行 `./pbs.sh`。直接运行脚本不会修改当前终端的 PATH。

接着执行：

```bash
PBS_HOST="$(hostname -s)"

qstat -Bf
pbsnodes "${PBS_HOST}" >/dev/null 2>&1 || \
  sudo /opt/pbs/bin/qmgr -c "create node ${PBS_HOST}"

sudo /opt/pbs/bin/qmgr -c "set server flatuid = True"
pbsnodes -a
```

`flatuid = True` 用于本教程的单节点环境，可解决提交作业时的 `qsub: Bad UID for job execution`。不要把这一设置直接照搬到多用户、不可信的多节点集群。

正常结果应满足：

- `qstat -Bf` 中 `server_state = Active`
- `pbsnodes -a` 中节点 `state = free`
- `resources_available.ncpus` 大于 `0`

首次创建节点后，等待 `state = free` 且 CPU 数量出现再提交作业。自动脚本会最多等待 120 秒，并在提交测试作业后主动触发一次调度周期，避免等待默认的 600 秒。

## 十、提交测试作业

```bash
cd ~
JOB_ID="$(printf 'hostname\nnproc\nsleep 10\n' | \
  qsub -N pbs_test -l select=1:ncpus=1)"
echo "提交成功，作业 ID：${JOB_ID}"
qstat -a

sleep 15
JOB_NUM="${JOB_ID%%.*}"
qstat -x "${JOB_ID}"
cat "$HOME/pbs_test.o${JOB_NUM}"
```

输出中应当能看到本机主机名以及 CPU 数量。作业很短，执行完后 `qstat -a` 为空是正常现象，可用 `qstat -x 作业ID` 查看历史状态。

## 十一、更换服务器 IP

OpenPBS 主机名绑定到真实网卡 IP，因此更换 IP 后必须更新 `/etc/hosts`。把 `update-openpbs-ip.sh` 放在 `/home/ubuntu`，然后执行：

```bash
cd /home/ubuntu
chmod +x update-openpbs-ip.sh
./update-openpbs-ip.sh
```

这个脚本会自动检测新 IP、备份并更新 `/etc/hosts`、重启 PBS，然后检查 Server 和节点。

如果以后扩展成多节点集群，所有节点必须通过 DNS 或各自的 `/etc/hosts` 把 PBS 主机名解析到真实、互通的局域网 IP。

## 十二、常见故障

### 1. `qstat: command not found`

```bash
source /etc/profile.d/pbs.sh
which qstat
```

不要安装系统提示的 `gridengine-client` 或 `slurm-wlm-torque`，它们不是 OpenPBS。

### 2. `The PBS server could not be found`

```bash
grep '^PBS_SERVER=' /etc/pbs.conf
getent ahostsv4 "$(hostname -s)"
```

`PBS_SERVER` 必须是当前主机名，并且该名称必须解析到真实网卡 IPv4，不能是 `127.0.1.1`。

### 3. `eval.h: No such file or directory`

```bash
cd ~/openpbs-23.06.06
sed -i 's|#include <eval.h>|#include <Python.h>|' \
  src/lib/Libpython/pbs_python_external.c
make
```

补丁生效后，Python 3.12 的 `Py_SetProgramName is deprecated` 等信息只是警告，不会导致编译失败。

### 4. `pbs conf variables not found: PBS_EXEC`

```bash
grep -E '^PBS_(SERVER|EXEC|HOME|START_)' /etc/pbs.conf
```

确认 `/etc/pbs.conf` 包含第七步列出的全部配置，不要只写 `PBS_SERVER`。

### 5. PostgreSQL 路径或 `pg_resetxlog` 报错

重新执行第六步的兼容命令，然后：

```bash
sudo systemctl restart pbs
sudo systemctl status pbs --no-pager
```

### 6. `qsub: Bad UID for job execution`

```bash
sudo /opt/pbs/bin/qmgr -c "set server flatuid = True"
sudo /opt/pbs/bin/qmgr -c "print server" | grep -i flatuid
id
getent passwd "$(whoami)"
```

应当看到 `flatuid = True`，并且当前用户能被本机用户数据库查询到。

### 7. 服务显示 active，但 `qstat` 连接被拒绝

先确认主机名是否错误地解析到回环地址：

```bash
hostname -s
ip -4 route get 1.1.1.1
getent ahostsv4 "$(hostname -s)"
tail -n 100 "/var/spool/pbs/server_logs/$(date +%Y%m%d)"
```

如果日志出现 `Could not find any usable IP address for host`，执行第十一节的 `update-openpbs-ip.sh`。

### 8. 首次初始化失败后，修正 IP 仍无法启动

仅限刚安装、还没有任何作业和配置的新机器。下面命令会删除 PBS 数据目录并重新初始化，已有集群禁止执行：

```bash
sudo systemctl stop pbs
sudo pkill -f '/var/spool/pbs/datastore' || true
sudo rm -rf /var/spool/pbs
sudo rm -f /etc/pbs.conf /etc/pbs.conf.23.06.06
sudo /opt/pbs/libexec/pbs_postinstall
```

然后重新执行第七节写入完整 `/etc/pbs.conf`，再执行第八节启动服务。

### 9. 服务仍然启动失败

复制下面四条命令的完整输出用于排错：

```bash
sudo systemctl status pbs --no-pager -l
sudo journalctl -u pbs -n 150 --no-pager
sudo tail -n 100 "/var/spool/pbs/server_logs/$(date +%Y%m%d)"
sudo tail -n 100 "/var/spool/pbs/mom_logs/$(date +%Y%m%d)"
```

## 参考资料

- [OpenPBS v23.06.06 官方发布页](https://github.com/openpbs/openpbs/releases/tag/v23.06.06)
- [OpenPBS v23.06.06 官方 INSTALL](https://github.com/openpbs/openpbs/blob/v23.06.06/INSTALL)
- [Ubuntu 24.04 安装经验帖](https://community.openpbs.org/t/installing-openpbs-on-ubuntu-24-04-my-experience/4060)

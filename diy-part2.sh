#!/bin/bash
#
# 基于 P3TERX/Actions-OpenWrt 模板改造
# File name: diy-part2.sh
# Description: RTL9617C OpenWrt DIY script part 2（在 .config 加载之后运行，cwd = openwrt 根目录）
#
#   1) 时区 Asia/Shanghai (CST-8)
#   2) 校验 files/www/iptv.m3u8 是否被带入（只校验，不生成）
#
# 本仓库原则：**除下面这两项，其余全部保持 ponwrt 上游默认**。
#   - 不改默认 LAN 地址（上游 192.168.1.1）
#   - 不改主机名（上游 OpenWrt）
#   - 不改主题（ponwrt 用 ImmortalWrt 的 luci feeds，默认已是 argon）
#   - 不加固件版本后缀（保持上游 DISTRIB_DESCRIPTION 原样）
#
# 想改其中任何一项时，在对应位置显式加回改写逻辑即可。

set -euo pipefail

echo "=========================================="
echo "默认值定制：时区 (diy-part2.sh)"
echo "=========================================="

# ---------------------------------------------------------
# 1. 修改 config_generate 的默认值（首次开机生成的 /etc/config/system）
#   只动时区，LAN / 主机名等保持上游。
# ---------------------------------------------------------
CFG="package/base-files/files/bin/config_generate"

if [ -f "$CFG" ]; then
  sed -i "s/option timezone.*/option timezone 'CST-8'/" "$CFG"
  sed -i "s/option zonename.*/option zonename 'Asia\/Shanghai'/" "$CFG"
  echo "✅ config_generate 默认时区 -> CST-8 / Asia/Shanghai"
else
  echo "::warning::未找到 $CFG，跳过默认值修改"
fi

# ---------------------------------------------------------
# 2. 校验 IPTV 列表已随 files/ 带入
#    workflow 在上一步已执行 `mv files openwrt/files`，OpenWrt 构建系统会把
#    files/ 的内容原样覆盖进 rootfs。这里只做存在性与内容校验，出问题早报错。
#    → 最终固件里的路径：/www/iptv.m3u8
#    → 访问地址：http://192.168.1.1/iptv.m3u8
# ---------------------------------------------------------
IPTV="files/www/iptv.m3u8"

if [ -f "$IPTV" ]; then
  if head -n 1 "$IPTV" | grep -q '^#EXTM3U'; then
    echo "✅ IPTV 列表已带入: /www/iptv.m3u8 ($(grep -c '^#EXTINF' "$IPTV") 个频道, $(wc -c < "$IPTV") 字节)"
  else
    echo "::error::$IPTV 首行不是 #EXTM3U，文件可能损坏"
    exit 1
  fi
else
  echo "::warning::files/www/iptv.m3u8 不存在，固件将不含 IPTV 列表"
fi

echo "=========================================="
echo "自定义"
echo "=========================================="

# ----------------------------------------------------------
# 1. 核心包 .config（先清旧条目，再追加，避免冲突）
# ----------------------------------------------------------
if [ -f .config ]; then
  sed -i \
    -e '/^CONFIG_PACKAGE_dnsmasq=/d' \
    -e '/^# CONFIG_PACKAGE_dnsmasq-full is not set/d' \
    -e '/^CONFIG_PACKAGE_luci-theme-argon=/d' \
    -e '/^CONFIG_PACKAGE_luci-app-argon-config=/d' \
    .config

  cat >> .config <<'EOF'
# CONFIG_PACKAGE_dnsmasq is not set
CONFIG_PACKAGE_dnsmasq-full=y
CONFIG_PACKAGE_dnsmasq_full_dhcpv6=y
CONFIG_PACKAGE_luci-theme-maofan=y
CONFIG_PACKAGE_luci-app-maofan=y
CONFIG_PACKAGE_maofan-data=y
CONFIG_PACKAGE_maofan-stun=y
CONFIG_PACKAGE_kmod-veth=y
CONFIG_PACKAGE_kmod-sched-bpf=y
CONFIG_PACKAGE_kmod-nft-core=y
CONFIG_PACKAGE_kmod-nfnetlink-queue=y
CONFIG_PACKAGE_kmod-nf-conntrack=y
# CONFIG_PACKAGE_luci-theme-argon is not set
# CONFIG_PACKAGE_luci-app-argon-config is not set
EOF
else
  echo "::error::.config 不存在，自定义配置无法写入"
  exit 1
fi

echo ".config 写入完成"

# ----------------------------------------------------------
# 2. 内核 BTF（honk eBPF 依赖）+ pahole + 99-honk 权限
# ----------------------------------------------------------
sudo -E apt-get -qq update || exit 1
sudo -E apt-get -qq install -y dwarves || exit 1

sed -i \
  -e 's/^# CONFIG_DEBUG_INFO is not set/CONFIG_DEBUG_INFO=y/' \
  -e 's/^# CONFIG_DEBUG_INFO_BTF is not set/CONFIG_DEBUG_INFO_BTF=y/' \
  -e 's/^CONFIG_DEBUG_INFO_REDUCED=y/# CONFIG_DEBUG_INFO_REDUCED is not set/' \
  target/linux/generic/config-6.18

echo 'CONFIG_KERNEL_DEBUG_INFO=y' >> .config
echo '# CONFIG_KERNEL_DEBUG_INFO_REDUCED is not set' >> .config
echo 'CONFIG_KERNEL_DEBUG_INFO_BTF=y' >> .config

chmod +x "$GITHUB_WORKSPACE/files/etc/hotplug.d/iface/99-honk"

echo "开启内核 BTF（honk eBPF 依赖）+ 安装 pahole"

# ----------------------------------------------------------
# 3. 补齐 aclocal 宏（缓存命中跳过 libtool 安装时缺 LT_INIT）
# ----------------------------------------------------------
mkdir -p staging_dir/host/share/aclocal
cp /usr/share/aclocal/libtool.m4 /usr/share/aclocal/ltdl.m4 /usr/share/aclocal/lt*.m4 staging_dir/host/share/aclocal/

# ----------------------------------------------------------
# 4. ECMPilot：Release 取 aarch64_cortex-a53 kit，离线 apk 注入 files/
# ----------------------------------------------------------
ECMP_TAG=$(curl -sIL -o /dev/null -w '%{url_effective}' "https://github.com/nxtrace/ECMPilot/releases/latest" | grep -oE 'tag/[^/]+$' | cut -d/ -f2)
ECMP_URL="https://github.com/nxtrace/ECMPilot/releases/latest/download/ECMPilot-$ECMP_TAG-aarch64_cortex-a53.tar.gz"

mkdir -p files/opt/ecmp files/etc/apk/keys files/etc/uci-defaults /tmp/ecmp_dl
for i in 1 2 3; do wget -T 60 -O /tmp/ecmp_dl/kit.tar.gz "$ECMP_URL" && break; done
[ -s /tmp/ecmp_dl/kit.tar.gz ] || exit 1

tar -xzf /tmp/ecmp_dl/kit.tar.gz -C /tmp/ecmp_dl
cp /tmp/ecmp_dl/*/ecmp-optimizer-*.apk /tmp/ecmp_dl/*/luci-app-ecmp-optimizer-*.apk /tmp/ecmp_dl/*/ecmpilot.rsa.pub files/opt/ecmp/ || exit 1
cp /tmp/ecmp_dl/*/ecmpilot.rsa.pub files/etc/apk/keys/ || exit 1

cat > files/etc/uci-defaults/99-ecmpilot << 'EOF'
#!/bin/sh
apk --no-network --repositories-file /dev/null --keys-dir /opt/ecmp add /opt/ecmp/ecmp-optimizer-*.apk /opt/ecmp/luci-app-ecmp-optimizer-*.apk || exit 1
rm -f /opt/ecmp/*.apk
uci set ecmp_optimizer.main.enabled=1
uci commit ecmp_optimizer
/etc/init.d/ecmp-optimizer enable
/etc/init.d/ecmp-optimizer start
exit 0
EOF
chmod +x files/etc/uci-defaults/99-ecmpilot

echo "ECMPilot 安装完成"

echo "=========================================="
echo "diy-part2.sh 完成"
echo "=========================================="

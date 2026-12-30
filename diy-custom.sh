#!/bin/bash
#
# 自定义层入口：由 fork 内 diy-part1.sh 末尾追加一行调用
#     bash "$GITHUB_WORKSPACE/diy-custom.sh"
# 运行时机：feeds update 之前，cwd = openwrt 源码根（= 仓库根）
#
# 与上游 diy-part1.sh 只耦合这一行，同步上游时冲突面最小。
#
set -o pipefail

# ---------------------------------------------------------
# MaoFan（猫点饭）LuCI 主题 monorepo
#   仓库根没有 Makefile，包分散在 packages/ 子目录：
#     luci-theme-maofan/、luci-app-maofan/、maofan-data/、maofan-stun/
#   展开到 package/maofan/，OpenWrt 才能按 package/*/*/Makefile 扫到。
#   主题自带 30-luci-theme-maofan 只注册不激活，此处补一行 mediaurlbase。
# ---------------------------------------------------------
MAOFAN_DIR="package/maofan"

if [ ! -f "$MAOFAN_DIR/luci-theme-maofan/Makefile" ]; then
  if [ ! -d "$MAOFAN_DIR/.git" ]; then
    echo "--- git clone huladabang/luci-theme-maofan -> $MAOFAN_DIR ---"
    git clone --depth 1 https://github.com/huladabang/luci-theme-maofan "$MAOFAN_DIR" 2>&1 | tail -3
  fi
  [ -d "$MAOFAN_DIR/packages" ] && mv "$MAOFAN_DIR/packages/"* "$MAOFAN_DIR/"
fi

for p in luci-theme-maofan luci-app-maofan maofan-data maofan-stun; do
  if [ ! -f "$MAOFAN_DIR/$p/Makefile" ]; then
    echo "::error::缺少 $MAOFAN_DIR/$p/Makefile，MaoFan 包无法被 defconfig 发现"
    exit 1
  fi
done

DEF="$MAOFAN_DIR/luci-theme-maofan/root/etc/uci-defaults/30-luci-theme-maofan"
grep -q 'luci.main.mediaurlbase' "$DEF" || sed -i "/luci.themes.Maofan=/a uci -q set luci.main.mediaurlbase='/luci-static/maofan'" "$DEF"

echo "✅ MaoFan 主题包就绪并设为默认（主题 + 面板 + 采集器 + STUN 由 defconfig 展开）"

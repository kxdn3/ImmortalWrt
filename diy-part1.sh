#!/bin/bash
#
# diy-part1.sh - Before Update feeds
#
# 集成方式说明：
#   * 标准 feed（仓库根目录每个子目录即一个包）用 src-git 添加，
#     例如 Vantage；这样 ./scripts/feeds update/install 能正确处理。
#   * 非标准 feed（如 PushBot 仓库根本身就是一个 Makefile）或单包仓库，
#     直接 git clone 到 package/ 下，不要写成 src-git，否则 feeds update
#     会报 "target pattern contains no '%'" 之类错误。
#
set -e

clone_pkg() {
    local repo="$1"
    local dir="$2"
    local attempt

    echo ">>> Clone $repo -> $dir"
    for attempt in 1 2 3; do
        rm -rf "$dir"
        if git clone --depth=1 "$repo" "$dir"; then
            return 0
        fi
        echo ">>> Clone $repo 失败, 重试 $attempt/3"
        sleep 5
    done

    echo ">>> Clone $repo 彻底失败" >&2
    return 1
}

# 在 ./scripts/feeds update -a 之后调用：此时 feeds 已更新、install 尚未
# 运行，适合对 feed 内容做最后的修补。workflow 在 feeds update 后会调用
# 本脚本 cleanup，下面在这里执行必要的 feed 补丁。
if [ "${1:-}" = "cleanup" ]; then
    # ------------------------------------------------------------
    # 关闭 sing-box 的 naive 出站（避免编译 libcronet / host gn）
    # ------------------------------------------------------------
    # 上游 sing-box 1.14.10 的 SING_BOX_BUILD_NAIVE_OUTBOUND 是 def_bool y 的无 prompt
    # 符号：在 .config 里写 `is not set` 会被 kconfig 忽略（make 告警 configuration is
    # out of sync，随后回到 y），所以必须改包 Makefile 才能关掉。
    # 开启它会让 sing-box 依赖 libcronet（Chromium 网络栈），而 libcronet 的
    # PKG_BUILD_DEPENDS:=gn/host；gn 在 ubuntu-22.04 runner 上用宿主 clang（14/15）
    # 编译，不支持 -std=c++23：
    #   error: invalid value 'c++23' in '-std=c++23'
    # 并且 libcronet 体积大、编译耗时长。用不到 naiveproxy 协议，改为默认关闭。
    SB_MK="feeds/packages/net/sing-box/Makefile"
    if [ -f "$SB_MK" ]; then
        sed -i 's/+SING_BOX_BUILD_NAIVE_OUTBOUND:libcronet//g' "$SB_MK"
        sed -i '/^[[:space:]]*config SING_BOX_BUILD_NAIVE_OUTBOUND[[:space:]]*$/{n;s/def_bool y/def_bool n/}' "$SB_MK"
        if grep -q 'SING_BOX_BUILD_NAIVE_OUTBOUND:libcronet' "$SB_MK" || \
           ! grep -A2 'config SING_BOX_BUILD_NAIVE_OUTBOUND' "$SB_MK" | grep -q 'def_bool n'; then
            echo "!! sing-box Makefile 补丁失败（上游可能已改动），请检查 $SB_MK" >&2
            exit 1
        fi
        echo "    - 已关闭 sing-box naive 出站（去掉 libcronet 依赖，默认值改为 n）"
    else
        echo "    ! 未找到 $SB_MK（可能路径变动），跳过"
    fi

    # ------------------------------------------------------------
    # 修复 HomeProxy「客户端设置」页与新版 luci-base 的 hosts API 不兼容
    # ------------------------------------------------------------
    # luci commit cd9cb55（2026-12）给 network.Hosts 新增 getIPHints()，并把
    # luci-app-firewall 的 tools/firewall.js 改为接收 Hosts 实例
    # （内部调用 hosts.getIPHints() / hosts.getMACHints()）。
    # HomeProxy 的 client.js 仍按旧表达式取 data[2]?.hosts（Hosts 实例内部的
    # 纯对象，没有方法），打开页面会报：
    #   TypeError: hosts.getIPHints is not a function
    # 改为直接传 network.getHostHints() 返回的 Hosts 实例即可。
    # HomeProxy 上游尚未跟进（client.js 最后更新 2026-10），待上游修复后可删。
    HP_CLIENT="feeds/luci/applications/luci-app-homeproxy/htdocs/luci-static/resources/view/homeproxy/client.js"
    if [ -f "$HP_CLIENT" ]; then
        if grep -q 'hosts = data\[2\]?\.hosts;' "$HP_CLIENT"; then
            sed -i 's/hosts = data\[2\]?\.hosts;/hosts = data[2];/' "$HP_CLIENT"
            echo "    - 已修复 HomeProxy client.js 的 hosts API 兼容性"
        fi
        if grep -q 'hosts = data\[2\]?\.hosts;' "$HP_CLIENT" || \
           ! grep -q 'hosts = data\[2\];' "$HP_CLIENT"; then
            echo "!! HomeProxy client.js 补丁校验失败（上游可能已改动），请检查 $HP_CLIENT" >&2
            exit 1
        fi
    else
        echo "    ! 未找到 $HP_CLIENT（可能路径变动），跳过"
    fi

    exit 0
fi

# Fluent 主题未启用（默认主题为 Vantage，无需第三个主题以缩小体积）
# 如需启用，取消下一行注释：
# echo 'src-git fluent https://github.com/LazuliKao/luci-theme-fluent.git;main' >> feeds.conf.default

# Vantage 主题 + 实时仪表盘（作者源 anothaDev，目标 OpenWrt 25.12 / 24.10）。
# 仓库是标准 feed 结构：根目录下每个子目录即一个包，因此用 src-git 添加，
# 由 feeds update/install 处理依赖；不要 clone 到 package/，否则要手工修相对路径。
#   luci-theme-vantage          外观（图标侧栏、Ctrl+K 命令面板、8 套明暗调色板）
#   luci-app-vantage            登录后的实时仪表盘（实时流量/CPU/内存、网络拓扑、
#                               物理网口、在线终端、连接跟踪、网络信息）
# 默认主题切换见 diy-part2.sh（luci 集合依赖 + .config）与
# files/etc/uci-defaults/zzzz-vantage-theme（首启最后强制选中）。
echo ">>> 添加 Vantage 主题 feed"
grep -q 'src-git vantage ' feeds.conf.default || \
    echo 'src-git vantage https://github.com/anothaDev/luci-theme-vantage.git;main' >> feeds.conf.default

# HomeProxy：ImmortalWrt 官方维护的 sing-box 透明代理平台。
# 已收录在 ImmortalWrt 官方 luci feed（applications/luci-app-homeproxy，随
# luci feed 同步更新），不需要额外添加第三方 feed（重复添加反而会与官方
# feed 的同名包冲突）。选包配置见 diy-part2.sh / .config：
# luci-app-homeproxy + sing-box + luci-i18n-homeproxy-zh-cn。

# luci-app-ttyd-strict：LuCI2 界面的 ttyd（带 zh_Hans 翻译、rpcd 后端），
# 只做界面层，不带 init/UCI 文件，不跟官方 ttyd 包冲突。
echo ">>> 添加 luci-app-ttyd-strict"
clone_pkg \
    https://github.com/rabbitrogi/luci-app-ttyd-strict \
    package/luci-app-ttyd-strict

# PushBot：仓库本身就是一个包（非标准 feed），直接 clone 到 package/
echo ">>> 添加 PushBot"
clone_pkg \
    https://github.com/zzsj0928/luci-app-pushbot \
    package/luci-app-pushbot

# Lucky (sirpdboy 版)：仓库里同时有界面包和核心包，必须拆开
# 否则核心包嵌在界面包里，编译时扫不到
echo ">>> 添加 Lucky (sirpdboy 版)"
clone_pkg \
    https://github.com/sirpdboy/luci-app-lucky.git \
    package/tmp-lucky

if [ -d package/tmp-lucky/lucky ]; then
    rm -rf package/lucky
    mv package/tmp-lucky/lucky package/lucky
else
    echo "    ! 警告: lucky 仓库里没有 lucky/ 子目录" >&2
    exit 1
fi
rm -rf package/luci-app-lucky
mv package/tmp-lucky package/luci-app-lucky

echo ">>> 修复第三方包的相对路径"
find package -maxdepth 5 -name Makefile \
    -exec sed -i \
    's|\.\./\.\./luci.mk|$(TOPDIR)/feeds/luci/luci.mk|g' {} \;
find package -maxdepth 5 -name Makefile \
    -exec sed -i \
    's|\.\./\.\./lang/golang/golang-package.mk|$(TOPDIR)/feeds/packages/lang/golang/golang-package.mk|g' {} \;

#!/bin/bash
# 把真实配置注入编好的未签名 IPA（注入后再给胖哥自签，签名才有效）。
# 用法：BRIDGE_TOKEN=专用token ./inject-config.sh LaojiaBridge-unsigned.ipa
# token 只经环境变量传入，不写进仓库、不打印到日志。
set -euo pipefail

IPA="${1:?用法: BRIDGE_TOKEN=xxx $0 <ipa路径>}"
: "${BRIDGE_TOKEN:?请用环境变量 BRIDGE_TOKEN 传入专用 token}"
[ "$BRIDGE_TOKEN" != "PLACEHOLDER_INJECT_AFTER_BUILD" ] || { echo "token 还是占位，拒绝注入"; exit 1; }

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
unzip -q "$IPA" -d "$WORK"
APP=$(find "$WORK/Payload" -name "*.app" -type d | head -1)
[ -n "$APP" ] || { echo "IPA 里找不到 .app"; exit 1; }

cat > "$APP/bridge-config.json" <<EOF
{"osaka": {"name": "大阪跳板", "serverAddr": "64.110.113.10", "serverPort": 17000, "token": "$BRIDGE_TOKEN", "remotePort": 15555}, "nas": {"name": "NAS直连", "serverAddr": "nas.yuanqiao.xyz", "serverPort": 17000, "token": "$BRIDGE_TOKEN", "remotePort": 15555}}
EOF

OUT="${IPA%.ipa}-injected.ipa"
(cd "$WORK" && zip -qr "$OLDPWD/$OUT" Payload)
echo "已注入，产物：$OUT（接下来给胖哥自签安装）"
unzip -l "$OUT" | grep -E "bridge-config|Payload/.*\.app/$" || true

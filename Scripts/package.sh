#!/bin/bash
set -euo pipefail

if [[ $# -lt 2 || ( $1 != development && $1 != release ) ]]; then
    echo '用法：Scripts/package.sh development|release 输出目录 [arm64] [x86_64]' >&2
    exit 2
fi
mode="$1"
output_arg="$2"
shift 2
if [[ $# -eq 0 ]]; then set -- "$(uname -m)"; fi
architectures=()
for arch in "$@"; do
    case "$arch" in arm64|x86_64) ;; *) echo "不支持架构 $arch" >&2; exit 2;; esac
    for selected in ${architectures[@]+"${architectures[@]}"}; do
        if [[ "$selected" == "$arch" ]]; then echo "重复架构 $arch" >&2; exit 2; fi
    done
    architectures+=("$arch")
done
parent="$(cd "$(dirname "$output_arg")" && pwd -P)"
output="$parent/$(basename "$output_arg")"
if [[ -e "$output" || -L "$output" ]]; then echo "输出路径已存在 $output" >&2; exit 2; fi
cd "$(dirname "$0")/.."
root="$(pwd -P)"

if [[ "$mode" == release ]]; then
    : "${HOPWORLD_PLUGIN_APPLE_TEAM:?需要 Developer ID Team ID}"
    : "${HOPWORLD_PLUGIN_CODESIGN_IDENTITY:?需要 Developer ID Application 签名身份}"
    : "${HOPWORLD_PLUGIN_ED25519_KEY_ID:?需要 Host 中配置的发行密钥 ID}"
    : "${HOPWORLD_PLUGIN_ED25519_KEY_FILE:?需要原始 32 字节 Ed25519 私钥文件}"
    : "${HOPWORLD_PLUGIN_NOTARY_PROFILE:?需要 notarytool 钥匙串配置}"
    : "${HOPWORLD_HOST_MIN:?需要最低 Host 版本}"
    : "${HOPWORLD_HOST_MAX_TESTED:?需要最高已测试 Host 版本}"
    team="$HOPWORLD_PLUGIN_APPLE_TEAM"
    [[ "$team" =~ ^[A-Z0-9]{10}$ && "$team" != DEVELOPMNT ]]
    key_id="$HOPWORLD_PLUGIN_ED25519_KEY_ID"
    key_file="$HOPWORLD_PLUGIN_ED25519_KEY_FILE"
    [[ -f "$key_file" && "$(stat -f %z "$key_file")" == 32 ]]
    minimum="$HOPWORLD_HOST_MIN"
    maximum="$HOPWORLD_HOST_MAX_TESTED"
else
    team="DEVELOPMNT"
    key_id="local-development"
    key_file="-"
    minimum="${HOPWORLD_HOST_MIN:-2.1.0}"
    maximum="${HOPWORLD_HOST_MAX_TESTED:-2.1.0}"
fi

stage="$(mktemp -d "$parent/.hopworld-location-stage.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
assets="$stage/assets"
mkdir "$assets"
swift_flags=()
if [[ "${HOPWORLD_SWIFT_DISABLE_SANDBOX:-0}" == 1 ]]; then swift_flags+=(--disable-sandbox); fi

tool_build="$stage/tool-build"
swift build ${swift_flags[@]+"${swift_flags[@]}"} --package-path "$root" --scratch-path "$tool_build" -c release --product LocationReleaseTool
tool_bin="$(swift build ${swift_flags[@]+"${swift_flags[@]}"} --package-path "$root" --scratch-path "$tool_build" -c release --show-bin-path)"
tool="$tool_bin/LocationReleaseTool"
read -r identifier version < <("$tool" identity)
cp "$root/LICENSE" "$assets/licenses.txt"

for arch in "${architectures[@]}"; do
    service_build="$stage/build-$arch"
    swift build ${swift_flags[@]+"${swift_flags[@]}"} --package-path "$root" --scratch-path "$service_build" -c release --arch "$arch" --product HopWorldLocationService
    service_bin="$(swift build ${swift_flags[@]+"${swift_flags[@]}"} --package-path "$root" --scratch-path "$service_build" -c release --arch "$arch" --show-bin-path)"
    service="$assets/service-$arch"
    cp "$service_bin/HopWorldLocationService" "$service"
    if [[ "$(xcrun lipo -archs "$service")" != "$arch" ]]; then echo "产物架构不符 $arch" >&2; exit 1; fi
    if [[ "$mode" == release ]]; then
        codesign --force --sign "$HOPWORLD_PLUGIN_CODESIGN_IDENTITY" --identifier "$identifier" \
            --options runtime --timestamp --entitlements "$root/HopWorldLocationService.entitlements" "$service"
        requirement="anchor apple generic and identifier \"$identifier\" and certificate leaf[subject.OU] = \"$team\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        codesign --verify --strict --all-architectures -R "$requirement" "$service"
    else
        codesign --force --sign - --identifier "$identifier" "$service"
        codesign --verify --strict --all-architectures "$service"
    fi
done

if [[ "$mode" == release ]]; then
    /usr/bin/ditto -c -k --keepParent "$assets" "$stage/notary.zip"
    notary_status=0
    xcrun notarytool submit "$stage/notary.zip" --keychain-profile "$HOPWORLD_PLUGIN_NOTARY_PROFILE" \
        --wait --timeout 30m --output-format json > "$stage/notary.json" || notary_status=$?
    "$tool" check-notary "$stage/notary.json"
    if [[ "$notary_status" != 0 ]]; then exit "$notary_status"; fi
    for arch in "${architectures[@]}"; do codesign --verify --check-notarization "$assets/service-$arch"; done
fi

public_key="$("$tool" seal "$assets" "$team" "$key_id" "$minimum" "$maximum" "$mode" "$key_file" "${architectures[@]}")"
"$tool" verify "$assets" "$team" "$key_id" "$public_key"
"$tool" move "$assets" "$output"
if [[ "$mode" == development ]]; then
    echo '产物使用临时开发密钥，本机可验收，正式 Host 不信任此开发团队。'
fi
printf '%s\n' "产物目录 $output" "插件版本 $version" "清单验签公钥 $public_key" "密钥 ID $key_id"

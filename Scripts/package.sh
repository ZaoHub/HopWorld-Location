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
build_source="$root"

if [[ "$mode" == release ]]; then
    sdk_path="${HOPWORLD_PLUGIN_SDK_PATH:-}"
    sdk_revision="${HOPWORLD_PLUGIN_SDK_REVISION:-}"
    sdk_url="${HOPWORLD_PLUGIN_SDK_URL:-}"
    sdk_version="${HOPWORLD_PLUGIN_SDK_VERSION:-}"
    if [[ -n "$sdk_path" && -z "$sdk_url" && -z "$sdk_version" && "$sdk_revision" =~ ^([0-9a-f]{40}|[0-9a-f]{64})$ ]]; then
        sdk_path="$(cd "$sdk_path" && pwd -P)"
        sdk_head="$(git -C "$sdk_path" rev-parse --verify HEAD)"
        sdk_changes="$(git --no-optional-locks -C "$sdk_path" status --porcelain --untracked-files=all -- .)"
        if [[ ! -f "$sdk_path/Package.swift" || "$sdk_head" != "$sdk_revision" || -n "$sdk_changes" ]]; then
            echo 'SDK 路径必须包含 SwiftPM 包，HEAD 必须匹配指定提交，且 SDK 目录必须保持干净。' >&2
            exit 2
        fi
        sdk_repo="$(git -C "$sdk_path" rev-parse --show-toplevel)"
        sdk_prefix="$(git -C "$sdk_path" rev-parse --show-prefix)"
    elif [[ -n "$sdk_url" && -n "$sdk_version" && -z "$sdk_path" && -z "$sdk_revision" ]]; then
        export HOPWORLD_PLUGIN_SDK_URL="$sdk_url" HOPWORLD_PLUGIN_SDK_VERSION="$sdk_version"
        unset HOPWORLD_PLUGIN_SDK_PATH HOPWORLD_PLUGIN_SDK_REVISION
    else
        echo '正式打包需要固定 SDK。请提供 URL 和精确版本，或提供本地路径和完整 Git 提交 SHA。' >&2
        exit 2
    fi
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
    key_id="${HOPWORLD_PLUGIN_DEV_KEY_ID:-local-development}"
    key_file="-"
    minimum="${HOPWORLD_HOST_MIN:-2.1.1}"
    maximum="${HOPWORLD_HOST_MAX_TESTED:-2.1.1}"
fi

stage="$(mktemp -d "$parent/.hopworld-location-stage.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
assets="$stage/assets"
mkdir "$assets"
swift_flags=()
if [[ "${HOPWORLD_SWIFT_DISABLE_SANDBOX:-0}" == 1 ]]; then swift_flags+=(--disable-sandbox); fi

if [[ "$mode" == release && -n "$sdk_path" ]]; then
    mkdir "$stage/sdk"
    sdk_tree="${sdk_revision}${sdk_prefix:+:${sdk_prefix%/}}"
    git -C "$sdk_repo" archive "$sdk_tree" | tar -xf - -C "$stage/sdk"
    export HOPWORLD_PLUGIN_SDK_PATH="$stage/sdk" HOPWORLD_PLUGIN_SDK_REVISION="$sdk_revision"
    unset HOPWORLD_PLUGIN_SDK_URL HOPWORLD_PLUGIN_SDK_VERSION
elif [[ "$mode" == release ]]; then
    build_source="$stage/source"
    mkdir "$build_source"
    cp -R "$root/Package.swift" "$root/Sources" "$root/Tests" "$build_source/"
    # Resolve once so both architectures and the packaging tool build against the same commit.
    swift package ${swift_flags[@]+"${swift_flags[@]}"} --package-path "$build_source" --scratch-path "$stage/tool-build" resolve
    swift_flags+=(--force-resolved-versions)
fi

tool_build="$stage/tool-build"
swift build ${swift_flags[@]+"${swift_flags[@]}"} --package-path "$build_source" --scratch-path "$tool_build" -c release --product LocationReleaseTool
tool_bin="$(swift build ${swift_flags[@]+"${swift_flags[@]}"} --package-path "$build_source" --scratch-path "$tool_build" -c release --show-bin-path)"
tool="$tool_bin/LocationReleaseTool"
read -r identifier version < <("$tool" identity)
cp "$root/LICENSE" "$assets/licenses.txt"

for arch in "${architectures[@]}"; do
    service_build="$stage/build-$arch"
    swift build ${swift_flags[@]+"${swift_flags[@]}"} --package-path "$build_source" --scratch-path "$service_build" -c release --arch "$arch" \
        -Xswiftc -gnone -Xswiftc -no-toolchain-stdlib-rpath --product HopWorldLocationService
    service_bin="$(swift build ${swift_flags[@]+"${swift_flags[@]}"} --package-path "$build_source" --scratch-path "$service_build" -c release --arch "$arch" --show-bin-path)"
    service="$assets/service-$arch"
    cp "$service_bin/HopWorldLocationService" "$service"
    # Remove the local debug map and any Xcode-only runtime search path before signing.
    xcrun strip -S -x "$service"
    while IFS= read -r toolchain_path; do
        xcrun install_name_tool -delete_rpath "$toolchain_path" "$service"
    done < <(xcrun otool -l "$service" | awk '/cmd LC_RPATH/ {r=1;next} r && $1=="path" {
        r=0; sub(/^ *path /,""); sub(/ \(offset [0-9]+\)$/,"")
        if (substr($0,1,1)=="/" && index($0,".xctoolchain/usr/lib/swift") && $0 ~ /macosx$/) print
    }')
    if LC_ALL=C grep -aEq '/(Users|Volumes|private/tmp|private/var/folders|var/folders|tmp)/' "$service"; then
        echo "打包失败，服务仍包含本机构建路径 $arch" >&2
        exit 1
    fi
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
    echo '开发包使用 ad-hoc 签名，未公证。请在信任该清单公钥的配套客户端中验收。'
fi
printf '%s\n' "产物目录 $output" "插件版本 $version" "清单验签公钥 $public_key" "密钥 ID $key_id"

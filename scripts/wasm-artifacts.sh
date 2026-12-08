#!/usr/bin/env bash
# Build and publish prebuilt wasm artifacts for the caller repository.
#
# The reusable workflow checks out the caller repository at the run ref and
# passes its path as REPO_DIR. Manifest updates (artifact_url + sha256) are
# committed to TARGET_BRANCH, which is intentionally unprotected so the bot
# can keep the dev branch ready for a normal dev -> main pull request.
set -uo pipefail
IFS=$'\n\t'

REPO_DIR="${REPO_DIR:?REPO_DIR is required}"
REPO_SLUG="${REPO_SLUG:?REPO_SLUG is required}"
TARGET_BRANCH="${TARGET_BRANCH:-dev}"
TMP="${RUNNER_TEMP:-/tmp}/wasm-artifacts"
SUMMARY="${GITHUB_STEP_SUMMARY:-/dev/null}"
BUILD_SHA="$(git -C "$REPO_DIR" rev-parse HEAD)"

mkdir -p "$TMP"
{
    echo "## Wasm artifacts (${REPO_SLUG})"
    echo
    echo "| Addon | Version | Result | SHA-256 |"
    echo "| --- | --- | --- | --- |"
} >> "$SUMMARY"

failures=0
updated=0
declare -a pending_paths=()
declare -a pending_urls=()
declare -a pending_shas=()
declare -a pending_names=()
declare -a pending_versions=()

error() { echo "::error::$*"; }

while IFS= read -r manifest; do
    [ -n "$manifest" ] || continue

    name="$(jq -r '.name // empty' "$manifest")"
    version="$(jq -r '.version // empty' "$manifest")"
    runtime="$(jq -r '.runtime // empty' "$manifest")"
    build="$(jq -r '.build // empty' "$manifest")"
    artifact_rel="$(jq -r '.artifact // empty' "$manifest")"

    [ -n "$name" ] && [ -n "$version" ] && [ -n "$build" ] || continue
    case "$runtime" in
        core|component|wasm) ;;
        *) continue ;;
    esac

    addon_dir="$(dirname "$manifest")"
    manifest_rel="${manifest#"$REPO_DIR"/}"
    artifact_abs="$(realpath -m "$addon_dir/$artifact_rel")"
    artifact_repo_rel="${artifact_abs#"$REPO_DIR"/}"

    # Addons that commit their artifact are already self-contained: the
    # installer prefers the checked-in file over artifact_url.
    if git -C "$REPO_DIR" ls-files --error-unmatch -- "$artifact_repo_rel" >/dev/null 2>&1; then
        echo "skip ${name} ${version}: artifact is committed"
        echo "| ${name} | ${version} | committed | - |" >> "$SUMMARY"
        continue
    fi

    tag="wasm-${name}-v${version}"
    url="https://github.com/${REPO_SLUG}/releases/download/${tag}/${name}.wasm"
    current_url="$(jq -r '.artifact_url // empty' "$manifest")"
    current_sha="$(jq -r '.sha256 // empty' "$manifest")"

    asset_exists=0
    if gh release view "$tag" --repo "$REPO_SLUG" --json assets --jq '.assets[].name' 2>/dev/null \
        | grep -qx "${name}.wasm"; then
        asset_exists=1
    fi

    # A version that already has a published asset and pinned manifest needs
    # no build. This is the fast path for unchanged versions.
    if [ "$asset_exists" -eq 1 ] && [ "$current_url" = "$url" ] && [ -n "$current_sha" ]; then
        echo "skip ${name} ${version}: already published"
        echo "| ${name} | ${version} | cached | ${current_sha} |" >> "$SUMMARY"
        continue
    fi

    sha=""
    result=""

    if [ "$asset_exists" -eq 1 ]; then
        echo "reuse ${name} ${version}: release ${tag}"
        rm -f "$TMP/${name}.wasm"
        if ! gh release download "$tag" --repo "$REPO_SLUG" \
            --pattern "${name}.wasm" --dir "$TMP" --clobber; then
            error "${manifest_rel}: failed to download ${name}.wasm from ${tag}"
            failures=$((failures + 1))
            continue
        fi
        sha="$(sha256sum "$TMP/${name}.wasm" | awk '{print $1}')"
        result="reused"
    else
        if [ -z "$artifact_rel" ]; then
            error "${manifest_rel}: build command has no artifact path"
            failures=$((failures + 1))
            continue
        fi

        echo "build ${name} ${version} (${runtime})"
        mkdir -p "$(dirname "$addon_dir/$artifact_rel")"
        if ! (cd "$addon_dir" && sh -c "$build"); then
            error "${manifest_rel}: build command failed: ${build}"
            failures=$((failures + 1))
            continue
        fi
        if [ ! -f "$addon_dir/$artifact_rel" ]; then
            error "${manifest_rel}: build did not produce ${artifact_rel}"
            failures=$((failures + 1))
            continue
        fi

        cp "$addon_dir/$artifact_rel" "$TMP/${name}.wasm"
        sha="$(sha256sum "$TMP/${name}.wasm" | awk '{print $1}')"

        if ! gh release view "$tag" --repo "$REPO_SLUG" >/dev/null 2>&1; then
            if ! gh release create "$tag" --repo "$REPO_SLUG" --target "$BUILD_SHA" \
                --title "${name} ${version} (wasm)" \
                --notes "Prebuilt wasm artifact for ${name} ${version}."; then
                error "${manifest_rel}: failed to create release ${tag}"
                failures=$((failures + 1))
                continue
            fi
        fi
        if ! gh release upload "$tag" "$TMP/${name}.wasm" --repo "$REPO_SLUG" --clobber; then
            error "${manifest_rel}: failed to upload ${name}.wasm to ${tag}"
            failures=$((failures + 1))
            continue
        fi
        result="built"
    fi

    echo "| ${name} | ${version} | ${result} | ${sha} |" >> "$SUMMARY"
    pending_paths+=("$manifest_rel")
    pending_urls+=("$url")
    pending_shas+=("$sha")
    pending_names+=("$name")
    pending_versions+=("$version")
done < <(find "$REPO_DIR" -name 'xfetch-*.json' -not -path '*/.git/*' | sort)

if [ ${#pending_paths[@]} -gt 0 ]; then
    cd "$REPO_DIR"
    git config user.name "github-actions[bot]"
    git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
    git fetch origin "$TARGET_BRANCH"
    if git show-ref --verify --quiet "refs/heads/$TARGET_BRANCH"; then
        git checkout "$TARGET_BRANCH"
    else
        git checkout -b "$TARGET_BRANCH" "origin/$TARGET_BRANCH"
    fi
    git reset --hard "origin/$TARGET_BRANCH"

    for i in "${!pending_paths[@]}"; do
        rel="${pending_paths[$i]}"
        file="$REPO_DIR/$rel"
        if [ ! -f "$file" ]; then
            error "${rel}: not found on ${TARGET_BRANCH}"
            failures=$((failures + 1))
            continue
        fi

        branch_name="$(jq -r '.name // empty' "$file")"
        branch_version="$(jq -r '.version // empty' "$file")"
        if [ "$branch_name" != "${pending_names[$i]}" ] \
            || [ "$branch_version" != "${pending_versions[$i]}" ]; then
            error "${rel}: ${TARGET_BRANCH} has ${branch_name}@${branch_version}, built ${pending_names[$i]}@${pending_versions[$i]}; refusing to update"
            failures=$((failures + 1))
            continue
        fi

        tmp="$(mktemp)"
        jq --arg url "${pending_urls[$i]}" --arg sha "${pending_shas[$i]}" \
            '.artifact_url = $url | .sha256 = $sha' "$file" > "$tmp" && mv "$tmp" "$file"
    done

    git add -- "${pending_paths[@]}" 2>/dev/null || true
    if ! git diff --cached --quiet; then
        git commit -m "chore(wasm): publish prebuilt artifacts [wasm-artifacts]"
        git push origin "$TARGET_BRANCH"
        updated=1
    fi
fi

if [ -n "${GITHUB_OUTPUT:-}" ]; then
    echo "updated=${updated}" >> "$GITHUB_OUTPUT"
fi

if [ "$failures" -ne 0 ]; then
    error "${failures} wasm addon(s) failed"
    exit 1
fi

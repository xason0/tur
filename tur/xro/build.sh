TERMUX_PKG_HOMEPAGE=https://github.com/ULTRAXAS/xro
TERMUX_PKG_DESCRIPTION="Xro 8.6 autonomous AI coding agent CLI by ULTRAXAS"
TERMUX_PKG_LICENSE="Apache-2.0"
TERMUX_PKG_LICENSE_FILE="LICENSE, NOTICE"
TERMUX_PKG_MAINTAINER="ULTRAXAS <contact@ultraxas.com>"
TERMUX_PKG_VERSION="3.0.3"
TERMUX_PKG_SRCURL="https://github.com/ULTRAXAS/xro/archive/refs/tags/v${TERMUX_PKG_VERSION}.tar.gz"
TERMUX_PKG_SHA256=98c2043463ab97d6c5c7b0b9a6efd3215f3cba353de62d42db82b95c4d51c8f0
TERMUX_PKG_DEPENDS="bun, opentui"
TERMUX_PKG_EXCLUDED_ARCHES="arm, i686"
TERMUX_PKG_BUILD_IN_SRC=true

termux_step_post_get_source() {
	# Only the CLI is packaged: drop the VS Code extension, examples,
	# evals, documentation and other monorepo bulk before installing deps.
	rm -rf docs evals apps/vscode apps/vscode-rollout apps/examples sdk/examples \
		.agents .changeset .claude .cline .clinerules .codex .github .greptile \
		.husky .kanban .vscode
	jq '.workspaces = ["sdk/packages/*", "apps/cli", "apps/cline-hub", "apps/cline-hub/src/webview"]
		| del(.scripts.prepare)' package.json > package.json.tmp
	mv package.json.tmp package.json
}

termux_step_make() {
	termux_setup_bun

	bun install
	bun --production -F './sdk/packages/*' build
	bun -F @cline/cline-hub build:webview

	# @opentui/core's native resolver is patched in source (bun's
	# "@opentui/core@0.4.3" patchedDependencies entry, patches/@opentui%2Fcore@0.4.3.patch)
	# to load the bionic-built libopentui.so from the `opentui` package when
	# process.platform === "android", instead of its musl/glibc prebuilts.
	# `bun install` above already applied that patch, so the installed
	# node_modules/@opentui/core bundle is already fixed for Termux.
	grep -q 'process.platform === "android"' \
		node_modules/.bun/@opentui+core@*/node_modules/@opentui/core/index-*.js ||
		termux_error_exit "@opentui/core@0.4.3 bun patch was not applied (android branch missing from resolver)"

	local -a _bun_args=(
		--target=bun
		--minify
		--outdir="$TERMUX_PKG_SRCDIR/dist-termux"
		--public-path="$TERMUX_PREFIX/lib/xro/"
		--external=@anthropic-ai/vertex-sdk
		--define 'process.env.NODE_ENV="production"'
	)
	local _p _v
	for _p in darwin-x64 darwin-arm64 win32-x64 win32-arm64 linux-x64 linux-arm64 linux-x64-musl linux-arm64-musl; do
		_bun_args+=(--external="@opentui/core-${_p}")
	done
	for _v in TELEMETRY_SERVICE_API_KEY ERROR_SERVICE_API_KEY OTEL_TELEMETRY_ENABLED \
		OTEL_LOGS_EXPORTER OTEL_METRICS_EXPORTER OTEL_TRACES_EXPORTER \
		CLINE_TRACE_SAMPLE_PERCENT CLINE_TRACE_RECORD_CONTENT \
		OTEL_EXPORTER_OTLP_PROTOCOL OTEL_EXPORTER_OTLP_ENDPOINT OTEL_EXPORTER_OTLP_HEADERS; do
		_bun_args+=(--define "process.env.${_v}=\"\"")
	done
	rm -rf dist-termux
	(cd apps/cli && bun build src/index.ts "${_bun_args[@]}")
}

termux_step_make_install() {
	install -d "$TERMUX_PREFIX/lib/xro"
	cp -a dist-termux/. "$TERMUX_PREFIX/lib/xro/"

	install -Dm644 sdk/packages/core/dist/extensions/plugin-sandbox-bootstrap.js \
		"$TERMUX_PREFIX/lib/xro/extensions/plugin-sandbox-bootstrap.js"
	install -d "$TERMUX_PREFIX/lib/xro/cline-hub"
	cp -a apps/cline-hub/dist/webview "$TERMUX_PREFIX/lib/xro/cline-hub/"
	install -Dm644 apps/cli/node_modules/@opentui/core/parser.worker.js \
		"$TERMUX_PREFIX/lib/xro/parser.worker.js"

	cat > "$TERMUX_PREFIX/bin/xro" <<-EOF
		#!${TERMUX_PREFIX}/bin/sh
		# Termux sets no locale by default, which makes UTF-8 box-drawing
		# glyphs (logo, prompt arrow, icons, em dash) render as mojibake.
		case "\$LC_ALL\$LC_CTYPE\$LANG" in
		*UTF-8*|*utf8*) ;;
		*)
			export LANG=en_US.UTF-8
			export LC_ALL=en_US.UTF-8
			;;
		esac
		exec bun "${TERMUX_PREFIX}/lib/xro/index.js" "\$@"
	EOF
	chmod 755 "$TERMUX_PREFIX/bin/xro"
}

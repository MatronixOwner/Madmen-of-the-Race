#!/usr/bin/env bash
# Сборка Windows-билда на раннере GitHub Actions.
# Любая ошибка превращается в аннотацию ::error:: с хвостом лога,
# чтобы сбой был виден без доступа к полному логу.

set -uo pipefail

LOG="$(mktemp)"
: > "$LOG"

step() {
	local name="$1"
	shift
	echo "=== $name ==="
	local rc=0
	{ "$@" ; } >>"$LOG" 2>&1 || rc=$?
	if [ "$rc" -ne 0 ]; then
		echo "::error::$name провалился (код $rc): $(tail -c 1200 "$LOG" | tr '\n' '|')"
		echo "--- хвост лога ---"
		tail -40 "$LOG"
		exit "$rc"
	fi
	tail -5 "$LOG"
}

GODOT_VERSION="${GODOT_VERSION:-4.7.2}"
BASE="https://github.com/godotengine/godot-builds/releases/download/${GODOT_VERSION}-stable"

download() {
	local url="$1" out="$2"
	# -L: редирект на CDN, --http1.1: некоторые CDN ломают HTTP/2 в curl
	curl -fL --http1.1 --retry 8 --retry-all-errors --retry-delay 3 \
		--connect-timeout 25 --max-time 900 -o "$out" "$url"
	ls -l "$out"
}

install_godot() {
	download "${BASE}/Godot_v${GODOT_VERSION}-stable_linux.x86_64.zip" godot.zip
	unzip -o -q godot.zip
	mv "Godot_v${GODOT_VERSION}-stable_linux.x86_64" godot
	chmod +x godot
	./godot --version
}

install_templates() {
	download "${BASE}/Godot_v${GODOT_VERSION}-stable_export_templates.tpz" templates.tpz
	# .tpz — это zip; проверяем целостность перед распаковкой
	unzip -t -q templates.tpz | tail -3
	unzip -o -q templates.tpz
	echo "Содержимое templates/:"
	ls templates | head -20
	mkdir -p "$HOME/.local/share/godot/export_templates"
	mv "templates/${GODOT_VERSION}.stable" "$HOME/.local/share/godot/export_templates/"
	ls "$HOME/.local/share/godot/export_templates/${GODOT_VERSION}.stable" | head -20
	# Windows-шаблоны обязательны для экспорта
	ls "$HOME/.local/share/godot/export_templates/${GODOT_VERSION}.stable" \
		| grep -q "windows_release_x86_64.exe"
}

import_project() {
	./godot --headless --import 2>&1 | tail -30
}

verify_scripts() {
	python3 tools/validate_scenes.py
}

export_exe() {
	mkdir -p build/windows
	./godot --headless --export-release "Windows Desktop" \
		"build/windows/MadmenOfTheRace.exe" 2>&1 | tail -40
	ls -la build/windows
}

step "Установка Godot" install_godot
step "Шаблоны экспорта" install_templates
step "Импорт проекта" import_project
step "Проверка сцен" verify_scripts
step "Экспорт EXE" export_exe

echo "::notice::Сборка успешна"

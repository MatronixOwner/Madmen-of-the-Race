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

# Ожидаемый размер файла из GitHub API (сверяем после скачивания).
remote_size() {
	local asset="$1"
	gh api "repos/godotengine/godot-builds/releases/tags/${GODOT_VERSION}-stable" \
		--jq ".assets[] | select(.name==\"${asset}\") | .size" 2>/dev/null || echo 0
}

local_size() {
	if [ -f "$1" ]; then stat -c %s "$1"; else echo 0; fi
}

download() {
	local url="$1" out="$2" asset="$3"
	local expected=""
	expected="$(remote_size "$asset")"
	echo "Ожидаемый размер ${asset}: ${expected:-неизвестен} байт"

	local attempt=1
	while [ "$attempt" -le 25 ]; do
		# -C - докачивает с места обрыва; -sS убирает прогресс-бар,
		# чтобы в логе оставались только ошибки.
		curl -fL -sS --http1.1 -C - \
			--connect-timeout 25 --speed-limit 1024 --speed-time 90 \
			-o "$out" "$url" && true

		local have=""
		have="$(local_size "$out")"
		echo "Попытка $attempt: есть $have байт"

		if [ "$expected" != "0" ] && [ "$have" = "$expected" ]; then
			echo "Размер совпал."
			return 0
		fi
		if [ "$expected" = "0" ] && [ "$have" -gt 0 ] && \
			unzip -t -q "$out" >/dev/null 2>&1; then
			echo "Архив целый."
			return 0
		fi
		attempt=$((attempt + 1))
		sleep 2
	done

	echo "Скачать не удалось: $url (получено $(local_size "$out") из ${expected:-?})"
	return 1
}

install_godot() {
	download "${BASE}/Godot_v${GODOT_VERSION}-stable_linux.x86_64.zip" godot.zip \
		"Godot_v${GODOT_VERSION}-stable_linux.x86_64.zip"
	unzip -o -q godot.zip
	mv "Godot_v${GODOT_VERSION}-stable_linux.x86_64" godot
	chmod +x godot
	./godot --version
}

install_templates() {
	download "${BASE}/Godot_v${GODOT_VERSION}-stable_export_templates.tpz" templates.tpz \
		"Godot_v${GODOT_VERSION}-stable_export_templates.tpz"
	# .tpz — это zip; проверяем целостность перед распаковкой
	echo "Проверка целостности архива..."
	unzip -t -q templates.tpz >/dev/null || { echo "Архив битый"; return 1; }
	unzip -o -q templates.tpz
	echo "Содержимое templates/:"
	ls templates | head -20
	# .tpz распаковывается плоско в templates/ — версию создаём сами
	TPL_DIR="$HOME/.local/share/godot/export_templates/${GODOT_VERSION}.stable"
	mkdir -p "$TPL_DIR"
	mv templates/* "$TPL_DIR"/
	ls "$TPL_DIR" | grep -E "windows" || true
	# Windows-шаблоны обязательны для экспорта
	if ! ls "$TPL_DIR" | grep -q "windows_release_x86_64.exe"; then
		echo "Нет windows_release_x86_64.exe в шаблонах"
		return 1
	fi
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

# Ищем в выводе Godot признаки реальных сбоев.
check_log_errors() {
	local log="$1"
	local label="$2"
	# Ошибки скриптов и шейдеров — всегда провал.
	if grep -qE "SCRIPT ERROR|Parse Error|SHADER ERROR|Failed to load|Cannot open file|Condition \"is_null\(\)\" is true" "$log"; then
		echo "Найдены ошибки в логе:"
		grep -nE "SCRIPT ERROR|Parse Error|SHADER ERROR|Failed to load|Cannot open file|is_null" "$log" | head -20
		return 1
	fi
	# Прочие ERROR — выводим, но не валим (Godot шумит на старте)
	if grep -q "ERROR" "$log"; then
		echo "Предупреждения в логе $label:"
		grep -n "ERROR" "$log" | head -15
	fi
	return 0
}

smoke_headless() {
	# Запуск без окна: проверяет загрузку сцен, GDScript, физику.
	local log
	log="$(mktemp)"
	timeout 180 ./godot --headless --path . --quit-after 300 >"$log" 2>&1
	local rc=$?
	tail -40 "$log"
	# 0 — норма, 124 — таймаут (зависание тоже плохо)
	if [ "$rc" -ne 0 ]; then
		echo "Headless-запуск завершился с кодом $rc"
		return 1
	fi
	check_log_errors "$log" "headless"
}

smoke_render() {
	# Запуск с программным рендером: компилирует шейдеры, ловит их ошибки.
	command -v xvfb-run >/dev/null || { echo "xvfb-run нет, пропускаю"; return 0; }
	local log
	log="$(mktemp)"
	# Программный рендер медленный: хватает нескольких кадров,
	# чтобы скомпилировать все шейдеры.
	timeout 600 xvfb-run --auto-servernum ./godot --path . \
		--rendering-driver opengl3 --resolution 320x180 \
		--quit-after 12 --fixed-fps 5 \
		>"$log" 2>&1
	local rc=$?
	tail -60 "$log"
	if [ "$rc" -ne 0 ]; then
		echo "Рендер-запуск завершился с кодом $rc"
		return 1
	fi
	check_log_errors "$log" "render"
}

step "Установка Godot" install_godot
step "Шаблоны экспорта" install_templates
step "Импорт проекта" import_project
step "Проверка сцен" verify_scripts
step "Смоук-тест (без окна)" smoke_headless
step "Смоук-тест (рендер)" smoke_render
capture_shots() {
	command -v xvfb-run >/dev/null || { echo "xvfb-run нет, пропускаю"; return 0; }
	mkdir -p shots
	timeout 900 xvfb-run --auto-servernum ./godot --path . \
		--rendering-driver opengl3 --resolution 1280x720 \
		res://tools/screenshot.tscn -- --out=shots --shots=5 \
		2>&1 | tee /tmp/shots.log | grep -E "shot|diag|ERROR|SHADER" | head -40
	# Диагностику — в аннотацию, чтобы было видно без доступа к логам.
	# Фильтр по простым ASCII-меткам, без скобок и спецсимволов.
	grep -E "diag|shot" /tmp/shots.log | head -14 > /tmp/diag.txt || true
	while IFS= read -r line; do
		[ -n "$line" ] && echo "::warning title=diag::$line"
	done < /tmp/diag.txt
	# godot создаёт .import рядом — в артефактах они не нужны
	rm -f shots/*.import
	local rc=${PIPESTATUS[0]}
	ls -la shots 2>/dev/null
	if [ -f shots/report.txt ]; then
		echo "=== ОТЧЁТ ==="
		cat shots/report.txt
	fi
	if [ "$rc" -ne 0 ]; then
		echo "Скриншоты не снялись (код $rc)"
		return 1
	fi
}

step "Скриншоты" capture_shots
step "Экспорт EXE" export_exe

echo "::notice::Сборка успешна"

#!/bin/sh
# Собирает окно поиска SideSearch и подключает команду s к ~/.zshrc.
# Запуск: ~/.config/nvim/side-search/install.sh
# После правки main.swift или ../chrome-keys/keys.js запустить ещё раз, чтобы пересобрать.
set -e
src="$(cd "$(dirname "$0")" && pwd)"
app="$HOME/.local/share/side-search/SideSearch.app"

if ! xcode-select -p >/dev/null 2>&1; then
  echo "Нет компилятора Swift. Выполните: xcode-select --install"
  echo "Когда установка закончится, запустите этот скрипт ещё раз."
  exit 1
fi

mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$src/Info.plist" "$app/Contents/Info.plist"
cp "$src/../chrome-keys/keys.js" "$app/Contents/Resources/keys.js"
swiftc -O "$src/main.swift" -o "$app/Contents/MacOS/SideSearch"
codesign --force -s - "$app" 2>/dev/null

line="source \"$src/s.zsh\""
if ! grep -qsF "$line" "$HOME/.zshrc"; then
  printf '\n# команда s: поиск в маленьком окне поверх Терминала\n%s\n' "$line" >> "$HOME/.zshrc"
fi

echo "Готово. Откройте новую вкладку Терминала и наберите: s запрос"
echo "Если окно поиска сейчас открыто, закройте его (Cmd+Esc), чтобы запустилась новая сборка."

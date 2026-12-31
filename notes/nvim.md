# Конспект: nvim

## Новый компьютер: программы для LSP

_2027-01-01_

### 1. Забрать конфиг

```bash
cd ~/.config/nvim && git pull
```

### 2. CSS, JSON, HTML, ESLint, Prettier

```bash
npm i -g vscode-langservers-extracted prettier
```

### 3. Узнать, чего ещё нет

```bash
for b in tsc biome pyright-langserver ruff lua-language-server rg \
         prettier vscode-{css,json,html,eslint}-language-server; do
  command -v $b >/dev/null || echo "нет: $b"
done
```

### 4. Поставить то, что напечатал шаг 3

```bash
npm i -g typescript               # tsc, нужен TypeScript 7
npm i -g @biomejs/biome           # biome
brew install pyright              # pyright-langserver
brew install ruff
brew install lua-language-server
brew install ripgrep              # rg
```

### 5. Проверить

Перезапустить nvim, открыть любой `.css`, набрать:

```vim
:checkhealth vim.lsp
```

В списке активных должен быть `cssls`.

### Если не работает

- **Нет подсказок ESLint** — он не установлен в самом проекте: `npm i` в папке проекта.
- **Всё пропало после `nvm use`** — у каждой версии Node свои программы: повторить шаг 2.

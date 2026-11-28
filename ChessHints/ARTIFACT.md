# Готовое дополнение ChessHints (ARM64)

Это библиотека и ресурсы, **не приложение и не IPA**.

В архиве сохранена структура, которую ожидает скрипт:

```text
ChessHints-addon/
  build/ChessHints.dylib
  build/ChessHints.bundle/
  tools/package_ipa.py
  tools/inspect_binary.py
  DETAILS.md
```

На Mac с Xcode Command Line Tools, Python 3 и вашей копией `Chess.app`:

```sh
cd ChessHints-addon
git clone https://github.com/tyilo/insert_dylib.git
xcrun clang -O2 insert_dylib/insert_dylib/main.c -o insert_dylib/insert_dylib-tool
python3 tools/package_ipa.py \
  --app "/полный/путь/Payload/Chess.app" \
  --insert-dylib "$PWD/insert_dylib/insert_dylib-tool" \
  --strip-extensions \
  --output "$PWD/build/Chess-Hints-unsigned.ipa"
```

Установите полученную IPA через AltStore. Исходная `Chess.app` не изменяется.
`--strip-extensions` убирает Watch и PlugIns только из выходной копии.
Пересобирать библиотеку командой `make` для этого архива не нужно.

Ограничения, проверка на устройстве и лицензии — в `DETAILS.md`.
Архив `stockfish-v19.0.1-source.tar.gz` содержит исходники версии движка
с инструкциями сборки из соответствующего upstream-коммита.
Успешная CI-сборка не гарантирует работу адаптера доски и WebKit на iPhone.

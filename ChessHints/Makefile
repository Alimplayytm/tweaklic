SDK := $(shell xcrun --sdk iphoneos --show-sdk-path)
CC := $(shell xcrun --sdk iphoneos --find clang)
OUT := build

.PHONY: all assets clean
all: assets $(OUT)/ChessHints.dylib

assets:
	python3 tools/prepare_assets.py

$(OUT)/ChessHints.dylib: Sources/ChessHints.m
	mkdir -p $(OUT)
	$(CC) -isysroot "$(SDK)" -arch arm64 -miphoneos-version-min=17.0 \
		-fobjc-arc -fmodules -Wall -Wextra -Werror -Wno-unused-parameter \
		-dynamiclib -install_name @executable_path/Frameworks/ChessHints.dylib \
		-framework UIKit -framework WebKit -framework Foundation \
		-framework QuartzCore -o "$@" "$<"
	codesign --force --sign - "$@"

clean:
	rm -f "$(OUT)/ChessHints.dylib"

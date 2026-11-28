SDK := $(shell xcrun --sdk iphoneos --show-sdk-path)
CC := $(shell xcrun --sdk iphoneos --find clang)
SWIFT := $(shell xcrun --sdk iphoneos --find swiftc)
OUT := build

.PHONY: all assets native clean
all: assets native $(OUT)/ChessHints.dylib

assets:
	python3 tools/prepare_assets.py

native:
	python3 tools/build_native_engine.py --target ios

$(OUT)/ChessHints.dylib: Sources/ChessHints.m Sources/ReflectionPosition.swift Sources/SwiftBoardReader.swift Sources/NativeStockfish.mm native
	mkdir -p $(OUT)
	$(CC) -isysroot "$(SDK)" -arch arm64 -miphoneos-version-min=17.0 \
		-fobjc-arc -fmodules -Wall -Wextra -Werror -Wno-unused-parameter \
		-c -o "$(OUT)/ChessHintsNative.o" "$<"
	$(CC) -isysroot "$(SDK)" -arch arm64 -miphoneos-version-min=17.0 \
		-std=c++17 -fobjc-arc -fmodules -Wall -Wextra -Werror \
		-c Sources/NativeStockfish.mm -o "$(OUT)/NativeStockfish.o"
	$(SWIFT) -sdk "$(SDK)" -target arm64-apple-ios17.0 -swift-version 5 \
		-warnings-as-errors -parse-as-library -emit-library -module-name ChessHintsSwift \
		Sources/ReflectionPosition.swift Sources/SwiftBoardReader.swift \
		"$(OUT)/ChessHintsNative.o" "$(OUT)/NativeStockfish.o" "$(OUT)/native-ios/libStockfishLite.a" -lc++ \
		-Xlinker -install_name -Xlinker @executable_path/Frameworks/ChessHints.dylib \
		-framework UIKit -framework WebKit -framework Foundation \
		-framework QuartzCore -o "$@"
	codesign --force --sign - "$@"

clean:
	rm -f "$(OUT)/ChessHints.dylib"

# Makefile for the xhisper macOS app

APP = build/xhisper.app
INSTALLED = $(HOME)/Applications/xhisper.app

all: app

app:
	swift build -c release
	rm -rf $(APP)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp "$$(swift build -c release --show-bin-path)/Xhisper" $(APP)/Contents/MacOS/
	cp Resources/Info.plist $(APP)/Contents/
	cp Resources/default_xhisperrc $(APP)/Contents/Resources/
	identity=$$(./signing-identity.sh) && \
	  codesign --force --sign "$$(echo "$$identity" | sed -n 1p)" \
	    --keychain "$$(echo "$$identity" | sed -n 2p)" --timestamp=none $(APP)
	codesign --verify --strict $(APP)

test:
	swift test

install: app
	mkdir -p "$(HOME)/Applications"
	rm -rf "$(INSTALLED)"
	cp -R $(APP) "$(INSTALLED)"
	@echo "Installed. Open it with: open $(INSTALLED)"

uninstall:
	rm -rf "$(INSTALLED)"

clean:
	rm -rf .build build

.PHONY: all app test install uninstall clean

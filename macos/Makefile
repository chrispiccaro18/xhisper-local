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

# ollama pull of the hf.co name fails on its metadata ("no Location header",
# Ollama 0.40.26), so fetch the file itself
CLEANUP_URL = https://huggingface.co/spokenly/cleanup-1-gguf/resolve/main/cleanup-1-q8_0.gguf
CLEANUP_SHA = 66509e0fe1578d2ac4b0773c79a6c83e8d6f218618dfe11e4532beacd999b6e8

cleanup-model:
	mkdir -p build/cleanup
	curl -fL -o build/cleanup/model.gguf $(CLEANUP_URL)
	echo "$(CLEANUP_SHA)  build/cleanup/model.gguf" | shasum -a 256 -c
	cp Resources/cleanup-1.Modelfile build/cleanup/Modelfile
	cd build/cleanup && ollama create xhisper-cleanup-1 -f Modelfile
	rm -rf build/cleanup

# Some versions of the Command Line Tools (26.3) have Swift Testing but don't
# look for it there; Xcode has no such folder and needs no flags
TESTING = $(wildcard $(shell xcode-select -p)/Library/Developer/Frameworks)
TEST_FLAGS = $(if $(TESTING),-Xswiftc -F -Xswiftc $(TESTING) -Xlinker -F -Xlinker $(TESTING) \
  -Xlinker -rpath -Xlinker $(TESTING))

test:
	swift test $(TEST_FLAGS)

install: app
	mkdir -p "$(HOME)/Applications"
	rm -rf "$(INSTALLED)"
	cp -R $(APP) "$(INSTALLED)"
	@echo "Installed. Open it with: open $(INSTALLED)"

uninstall:
	rm -rf "$(INSTALLED)"

clean:
	rm -rf .build build

.PHONY: all app cleanup-model test install uninstall clean

APP := build/IAP Connect.app
INSTALL_DIR ?= /Applications

.PHONY: build app debug-app run test test-freerdp install dmg clean signing

build:            ## Зібрати debug-бінарник
	swift build

test:             ## Запустити тести
	swift test

test-freerdp:     ## Перевірити аргументи на справжньому sdl-freerdp (повільно)
	IAPCONNECT_FREERDP_TESTS=1 swift test --filter FreeRDPTests

app:              ## Зібрати release-версію build/IAP Connect.app
	scripts/build-app.sh release

debug-app:        ## Зібрати debug-версію .app
	scripts/build-app.sh debug

run: debug-app    ## Зібрати й запустити
	open "$(APP)"

install: app      ## Встановити в /Applications (інша тека: make install INSTALL_DIR=~/Applications)
	mkdir -p "$(INSTALL_DIR)"
	rm -rf "$(INSTALL_DIR)/IAP Connect.app"
	cp -R "$(APP)" "$(INSTALL_DIR)/"
	@# Стара копія з попередніх версій (ставились у ~/Applications) — щоб у Spotlight не було двох.
	@if [ "$(INSTALL_DIR)" != "$(HOME)/Applications" ] && [ -d "$(HOME)/Applications/IAP Connect.app" ]; then \
		rm -rf "$(HOME)/Applications/IAP Connect.app"; echo "Видалено стару копію з ~/Applications"; fi
	@echo "Встановлено: $(INSTALL_DIR)/IAP Connect.app"

dmg:              ## Зібрати build/IAP-Connect-<версія>.dmg для колег (Apple Silicon + Intel)
	scripts/make-dmg.sh

signing:          ## Створити локальний сертифікат для стабільного підпису (один раз)
	scripts/setup-signing.sh

clean:            ## Видалити артефакти збірки
	rm -rf .build build

APP := build/IAP Connect.app

.PHONY: build app debug-app run test test-freerdp install clean signing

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

install: app      ## Скопіювати в ~/Applications
	mkdir -p "$(HOME)/Applications"
	rm -rf "$(HOME)/Applications/IAP Connect.app"
	cp -R "$(APP)" "$(HOME)/Applications/"
	@echo "Встановлено: $(HOME)/Applications/IAP Connect.app"

signing:          ## Створити локальний сертифікат для стабільного підпису (один раз)
	scripts/setup-signing.sh

clean:            ## Видалити артефакти збірки
	rm -rf .build build

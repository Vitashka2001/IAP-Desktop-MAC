APP := build/IAP Connect.app

.PHONY: build app debug-app run test install clean

build:            ## Зібрати debug-бінарник
	swift build

test:             ## Запустити тести
	swift test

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

clean:            ## Видалити артефакти збірки
	rm -rf .build build

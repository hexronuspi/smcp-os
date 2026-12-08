# SMCP monorepo
#   make dev      -> start the server + the app in a Linux desktop window (Ctrl+C / q stops both)
#   make server   -> start only the server
#   make app      -> start only the app (Linux window)
#   make phone    -> run the app on a USB-connected Android phone
#   make apk      -> build release APKs for Android (one per CPU type)
#   make linux    -> build a release Linux desktop app
#   make setup    -> fetch Go modules + Flutter packages
#   make clean    -> remove build outputs

APP     ?= smcp
APP_DIR := apps/$(APP)

.PHONY: dev server app phone apk linux setup clean

dev: setup
	@echo "🚀 Starting server + $(APP) (Linux window)..."
	@trap 'kill 0' EXIT INT TERM; \
	(cd server && go run ./cmd/smcp) & \
	sleep 2; \
	cd $(APP_DIR) && flutter run -d linux

server:
	cd server && go run ./cmd/smcp

app:
	cd $(APP_DIR) && flutter run -d linux

phone:
	cd $(APP_DIR) && flutter run

apk:
	cd $(APP_DIR) && flutter build apk --release --split-per-abi
	@echo "📦 APKs: $(APP_DIR)/build/app/outputs/flutter-apk/"

linux:
	cd $(APP_DIR) && flutter build linux --release
	@echo "📦 Linux app: $(APP_DIR)/build/linux/x64/release/bundle/"

setup:
	@cd server && go mod download
	@cd $(APP_DIR) && flutter pub get >/dev/null

clean:
	cd $(APP_DIR) && flutter clean
	rm -f server/smcp

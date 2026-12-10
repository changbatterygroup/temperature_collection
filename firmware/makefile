# One makefile for every sensor module.
#
#   make upload MODULE=<hostname>       first flash over USB
#   make upload-ota MODULE=<hostname>   update one module over WiFi
#   make upload-ota-all                 update every module in modules.conf
#
# Shared secrets live in secrets.mk (copy secrets.mk.example). Per-module
# values (hostname, topic, IP) come from ../modules.conf. Build and upload
# commands are not echoed, because they contain the secrets. If one module needs a
# different value for a shared secret, put it in secrets.<hostname>.mk.

FIRMWARE_DIR := $(patsubst %/,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))
MODULES_FILE ?= $(abspath $(FIRMWARE_DIR)/../modules.conf)
SECRETS_FILE ?= $(FIRMWARE_DIR)/secrets.mk

BOARD_FQBN := esp8266:esp8266:nodemcuv2
# Serial port: PORT=..., else the one USB serial port arduino-cli finds.
PORT ?=
FIND_PORT = $$(python3 -I "$(FIRMWARE_DIR)/../scripts/board_list.py" 2s | awk -F'\t' '$$1 == "serial" && $$2 ~ /^\/dev\/tty(USB|ACM)/ {print $$2}')
# Shell snippet: sets $$port, or stops with a message.
RESOLVE_PORT = port="$(PORT)"; \
	if [ -z "$$port" ]; then \
		ports="$(FIND_PORT)"; n=$$(printf '%s' "$$ports" | grep -c .); \
		if [ "$$n" = 0 ]; then echo "Error: no module on USB (/dev/ttyUSB*, /dev/ttyACM*). Check it's a data cable; 'sudo dmesg -w' while replugging shows what attaches."; exit 1; fi; \
		if [ "$$n" != 1 ]; then echo "Error: several USB serial ports:" $$ports "- pass PORT=..."; exit 1; fi; \
		port="$$ports"; \
	fi; \
	if [ ! -e "$$port" ]; then echo "Error: $$port not found. Pass PORT=..."; exit 1; fi
BAUD_RATE := 115200
CLI := arduino-cli

# Rows of modules.conf without comments or blank lines.
MODULE_ROWS = awk '!/^[[:space:]]*\#/ && NF' '$(MODULES_FILE)'

# Only the targets that build firmware need a module and the secrets.
MODULE_TARGETS := compile upload upload-ota
ifneq ($(filter $(MODULE_TARGETS),$(MAKECMDGOALS)),)

  ifeq ($(wildcard $(SECRETS_FILE)),)
    $(error $(SECRETS_FILE) not found. Copy secrets.mk.example to secrets.mk and fill it in)
  endif
  include $(SECRETS_FILE)

  ifndef MODULE
    $(error MODULE is not set. Use e.g. make $(firstword $(MAKECMDGOALS)) MODULE=lab  (see: make list))
  endif

  MODULE_ROW := $(shell $(MODULE_ROWS) | awk -v m='$(MODULE)' '$$1 == m {print $$2, $$3; exit}')
  ifeq ($(MODULE_ROW),)
    $(error Module '$(MODULE)' is not in $(MODULES_FILE). Add it there first (see: make list))
  endif

  -include $(FIRMWARE_DIR)/secrets.$(MODULE).mk

  OTA_HOSTNAME := $(MODULE)
  TOPIC := $(word 1,$(MODULE_ROW))
  LOCAL_ESP_IP := $(word 2,$(MODULE_ROW))

  ifndef WIFI_SSID
    $(error WIFI_SSID is not defined. Set it in $(SECRETS_FILE))
  endif
  ifndef WIFI_PASS
    $(error WIFI_PASS is not defined. Set it in $(SECRETS_FILE))
  endif
  ifndef OTA_PASSWORD
    $(error OTA_PASSWORD is not defined. Set it in $(SECRETS_FILE))
  endif
  ifndef SERVER_IP
    $(error SERVER_IP is not defined. Set it in $(SECRETS_FILE))
  endif
  ifndef API_KEY
    $(error API_KEY is not defined. Set it in $(SECRETS_FILE))
  endif
endif

# Each module gets its own build folder: the defines differ per module, so a
# shared build cache could flash one module with another's topic.
BUILD_DIR := $(FIRMWARE_DIR)/build/$(MODULE)

BUILD_FLAGS := \
    -DWIFI_SSID="\"$(WIFI_SSID)\"" \
    -DWIFI_PASS="\"$(WIFI_PASS)\"" \
    -DOTA_HOSTNAME="\"$(OTA_HOSTNAME)\"" \
    -DOTA_PASSWORD="\"$(OTA_PASSWORD)\"" \
    -DSERVER_IP="\"$(SERVER_IP)\"" \
    -DAPI_KEY="\"$(API_KEY)\"" \
    -DTOPIC="\"$(TOPIC)\""

.PHONY: help list compile upload upload-ota upload-ota-all monitor clean

help:
	@echo "------------------------------------------------------------------"
	@echo " ESP8266 sensor modules"
	@echo "------------------------------------------------------------------"
	@echo "  make list                        - Show the modules in modules.conf."
	@echo "  make compile MODULE=<name>       - Compile the sketch for one module."
	@echo "  make upload MODULE=<name>        - Compile and upload via USB (finds the port, or PORT=...)."
	@echo "  make upload-ota MODULE=<name>    - Compile and upload over WiFi (OTA)."
	@echo "  make upload-ota-all              - OTA-update every module with an IP."
	@echo "  make monitor                     - Serial monitor (finds the port, or PORT=...)."
	@echo "  make clean                       - Delete build output."
	@echo "------------------------------------------------------------------"

list:
	@$(MODULE_ROWS) | awk 'BEGIN {printf "%-16s %-28s %s\n", "HOSTNAME", "TOPIC", "IP"} {printf "%-16s %-28s %s\n", $$1, $$2, $$3}'

compile:
	@echo "--- Compiling $(MODULE) (topic $(TOPIC), SSID $(WIFI_SSID)) ---"
	@$(CLI) compile --fqbn $(BOARD_FQBN) \
		--build-path "$(BUILD_DIR)" \
		--build-property "build.extra_flags=$(BUILD_FLAGS)" \
		"$(FIRMWARE_DIR)"

upload: compile
	@$(RESOLVE_PORT); \
	echo "--- Uploading $(MODULE) to $$port via USB ---"; \
	$(CLI) upload -p "$$port" --fqbn $(BOARD_FQBN) --input-dir "$(BUILD_DIR)" "$(FIRMWARE_DIR)"

upload-ota: compile
	@if [ "$(LOCAL_ESP_IP)" = "-" ] || [ -z "$(LOCAL_ESP_IP)" ]; then \
		echo "Error: $(MODULE) has no IP in modules.conf yet. Flash it over USB and run scripts/add_module.sh first."; exit 1; fi
	@echo "--- Uploading $(MODULE) to $(LOCAL_ESP_IP) via OTA ---"
	@$(CLI) upload --port $(LOCAL_ESP_IP) \
		--fqbn $(BOARD_FQBN) \
		--input-dir "$(BUILD_DIR)" \
		--upload-field password=$(OTA_PASSWORD) \
		"$(FIRMWARE_DIR)"

upload-ota-all:
	@failed=""; \
	for m in $$($(MODULE_ROWS) | awk '$$3 != "-" && $$3 != "" {print $$1}'); do \
		$(MAKE) --no-print-directory -f "$(FIRMWARE_DIR)/makefile" upload-ota MODULE=$$m || failed="$$failed $$m"; \
	done; \
	if [ -n "$$failed" ]; then echo "--- OTA failed for:$$failed ---"; exit 1; fi; \
	echo "--- All modules updated ---"

monitor:
	@$(RESOLVE_PORT); \
	echo "--- Serial monitor on $$port (Ctrl+C to exit) ---"; \
	$(CLI) monitor -p "$$port" --config baudrate=$(BAUD_RATE)

clean:
	@echo "--- Cleaning build output ---"
	@rm -rf "$(FIRMWARE_DIR)/build"

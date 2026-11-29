CC := xcrun clang
CFLAGS := -fobjc-arc -fblocks -Wall -Wextra -Werror
TOOLS := luthfi_probe luthfi_basicconfig luthfi_eacs luthfi_eacs_gui
BINS := $(addprefix build/,$(TOOLS))

.PHONY: all check clean
all: $(BINS)

build:
	mkdir -p build

build/luthfi_probe: src/luthfi_probe.m resources/luthfi_probe.Info.plist | build
	$(CC) $(CFLAGS) -framework Foundation -framework CoreBluetooth -Wl,-sectcreate,__TEXT,__info_plist,resources/luthfi_probe.Info.plist $< -o $@

build/luthfi_basicconfig: src/luthfi_basicconfig.m resources/luthfi_basicconfig.Info.plist | build
	$(CC) $(CFLAGS) -framework Foundation -Wl,-sectcreate,__TEXT,__info_plist,resources/luthfi_basicconfig.Info.plist $< -o $@

build/luthfi_eacs: src/luthfi_eacs.m resources/luthfi_eacs.Info.plist | build
	$(CC) $(CFLAGS) -framework Foundation -Wl,-sectcreate,__TEXT,__info_plist,resources/luthfi_eacs.Info.plist $< -o $@

# Same one-command client, but accepts the pairing code from NEARD_PAIRING_CODE
# so a GUI can launch it without an interactive TTY. Used by LuthfiEraseWireless.
build/luthfi_eacs_gui: src/luthfi_eacs_gui.m resources/luthfi_eacs.Info.plist | build
	$(CC) $(CFLAGS) -framework Foundation -Wl,-sectcreate,__TEXT,__info_plist,resources/luthfi_eacs.Info.plist $< -o $@

# Offline checks only: no scan, connection, pairing, or erase.
check: all
	./build/luthfi_probe --check
	./build/luthfi_probe --test-parser
	./build/luthfi_basicconfig --check
	./build/luthfi_eacs --check
	./build/luthfi_eacs --selftest

clean:
	rm -rf build

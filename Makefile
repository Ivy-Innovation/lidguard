# lidguard
#
#   make             build the fan helper, libexec/lidguard-smc (needs the Xcode Command Line Tools)
#   make test        build it, then run the bats suite (no root, no real pmset, no fan write: everything runs against
#                    fakes; one case reads the real SMC through the helper, read-only)
#   make lint        shellcheck every shell file, lint the plist templates, compile the helper with warnings as errors
#   sudo make install     copy lidguard into PREFIX and install the guard (needs root; changes system settings)
#   sudo make install PASSWORDLESS=1   the same, and let the installing user run the guard without a password
#   sudo make uninstall   switch lid-closed running off, remove the guard and the files under PREFIX

PREFIX ?= /usr/local
BINDIR = $(PREFIX)/bin
LIBEXECDIR = $(PREFIX)/libexec
SHAREDIR = $(PREFIX)/share/lidguard

CC ?= cc
# A universal binary by default; ARCHS= builds for this Mac only (the Homebrew formula does that).
ARCHS ?= -arch arm64 -arch x86_64
SMC_CFLAGS = -Wall -Wextra -Werror -O2 -mmacosx-version-min=12.0
SMC = libexec/lidguard-smc

SHELL_FILES = bin/lidguard libexec/lidguard-guard scripts/smoke-local.sh scripts/release.sh app/build.sh test/helper.bash $(wildcard test/fakes/*)
PLISTS = launchd/io.ivy.lidguard.guard.plist launchd/io.ivy.lidguard.reset.plist

.PHONY: all smc test lint install uninstall check clean

all: smc

smc: $(SMC)

$(SMC): src/lidguard-smc.c
	$(CC) $(SMC_CFLAGS) $(ARCHS) -framework IOKit -o $@ src/lidguard-smc.c

check: lint test

test: $(SMC)
	bats test

lint:
	shellcheck -x $(SHELL_FILES)
	shellcheck -s bash -e SC2016,SC2030,SC2031 test/*.bats
	plutil -lint $(PLISTS)
	$(CC) $(SMC_CFLAGS) -fsyntax-only src/lidguard-smc.c

clean:
	rm -f $(SMC)

install: $(SMC)
	install -d -m 755 $(BINDIR) $(LIBEXECDIR) $(SHAREDIR)
	install -m 755 bin/lidguard $(BINDIR)/lidguard
	install -m 755 libexec/lidguard-guard $(LIBEXECDIR)/lidguard-guard
	install -m 755 $(SMC) $(LIBEXECDIR)/lidguard-smc
	install -m 644 $(PLISTS) etc/lidguard.conf.example $(SHAREDIR)/
	$(BINDIR)/lidguard install $(if $(PASSWORDLESS),--passwordless)

uninstall:
	-$(BINDIR)/lidguard uninstall
	rm -f $(BINDIR)/lidguard
	rm -rf $(SHAREDIR)
	@echo "lidguard: removed. $(LIBEXECDIR)/lidguard-guard and lidguard-smc went with 'lidguard uninstall'."

# make app: test and build the menu-bar app, app/build/lidguard.app (macOS, Xcode 16 or later; see app/README.md)
.PHONY: app
app:
	app/build.sh

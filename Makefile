# lidguard
#
#   make test        run the bats suite (no root, no real pmset: everything runs against fakes)
#   make lint        shellcheck every shell file and lint the plist templates
#   sudo make install     copy lidguard into PREFIX and install the guard (needs root; changes system settings)
#   sudo make install PASSWORDLESS=1   the same, and let the installing user run the guard without a password
#   sudo make uninstall   switch lid-closed running off, remove the guard and the files under PREFIX

PREFIX ?= /usr/local
BINDIR = $(PREFIX)/bin
LIBEXECDIR = $(PREFIX)/libexec
SHAREDIR = $(PREFIX)/share/lidguard

SHELL_FILES = bin/lidguard libexec/lidguard-guard scripts/smoke-local.sh test/helper.bash $(wildcard test/fakes/*)
PLISTS = launchd/io.ivy.lidguard.guard.plist launchd/io.ivy.lidguard.reset.plist

.PHONY: test lint install uninstall check

check: lint test

test:
	bats test

lint:
	shellcheck -x $(SHELL_FILES)
	shellcheck -s bash -e SC2016,SC2030,SC2031 test/*.bats
	plutil -lint $(PLISTS)

install:
	install -d -m 755 $(BINDIR) $(LIBEXECDIR) $(SHAREDIR)
	install -m 755 bin/lidguard $(BINDIR)/lidguard
	install -m 755 libexec/lidguard-guard $(LIBEXECDIR)/lidguard-guard
	install -m 644 $(PLISTS) etc/lidguard.conf.example $(SHAREDIR)/
	$(BINDIR)/lidguard install $(if $(PASSWORDLESS),--passwordless)

uninstall:
	-$(BINDIR)/lidguard uninstall
	rm -f $(BINDIR)/lidguard
	rm -rf $(SHAREDIR)
	@echo "lidguard: removed. $(LIBEXECDIR)/lidguard-guard was the guard itself and is gone with 'lidguard uninstall'."

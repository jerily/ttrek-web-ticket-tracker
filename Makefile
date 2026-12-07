PREFIX ?= /usr/local
TCLSH ?= tclsh9.1
PACKAGE_DIR = $(DESTDIR)$(PREFIX)/lib/ttrek-web-ticket-tracker0.1.10

.PHONY: install
install:
	install -d "$(PACKAGE_DIR)"
	cp -R assets i18n pkgIndex.tcl app.json docs defaults README.md tracker.tcl handler.tcl library schemas sql templates "$(PACKAGE_DIR)/"

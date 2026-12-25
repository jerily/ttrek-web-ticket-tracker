PREFIX ?= /usr/local
TCLSH ?= tclsh9.1
PACKAGE_DIR = $(DESTDIR)$(PREFIX)/lib/ttrek-web-ticket-tracker0.3.3

.PHONY: install
install:
	install -d "$(PACKAGE_DIR)"
	cp -R assets i18n pkgIndex.tcl LICENSE app.json docs README.md tracker.tcl handler.tcl library api sql templates "$(PACKAGE_DIR)/"

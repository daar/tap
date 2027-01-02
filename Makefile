# TapLib is used as source; this is for its own tests and for tapbless

FPC = fpc

all: tools/tapbless

tools/tapbless: tools/tapbless.pp src/*.pas
	mkdir -p lib
	$(FPC) -Fusrc -FUlib -o$(CURDIR)/tools/tapbless tools/tapbless.pp

test:
	mkdir -p lib
	$(FPC) -Fusrc -FUlib -o$(CURDIR)/lib/selftest tests/selftest.pp
	lib/selftest

clean:
	rm -rf lib tools/tapbless

.PHONY: all test clean

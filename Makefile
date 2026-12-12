# Build VFD.COM, the vfd16 M1 feasibility prototype, with NASM.
#   make          builds vfd.com
#   make test     tests it on GR-DOS in QEMU (tests/grdos.sh)
#   make clean

NASM ?= nasm
VERSION := $(shell cat VERSION)

vfd.com: vfd.asm VERSION
	$(NASM) -f bin '-DVERSION="$(VERSION)"' -o $@ vfd.asm

# Test helpers, never part of a release: the master boot record of the
# tests' hard disk, and a program that tries to write with critical
# errors failed.
build/mbr.bin: tests/mbr.asm
	@mkdir -p build
	$(NASM) -f bin -o $@ $<

build/wrtest.com: tests/wrtest.asm
	@mkdir -p build
	$(NASM) -f bin -o $@ $<

test: vfd.com build/wrtest.com build/mbr.bin
	sh tests/grdos.sh $(CURDIR)/vfd.com $(CURDIR)/build/wrtest.com \
	  $(CURDIR)/build/mbr.bin

clean:
	rm -f vfd.com build/mbr.bin build/wrtest.com

.PHONY: test clean

# Build VFD.COM, the vfd16 M1 feasibility prototype, and VFDTRACE.COM,
# its investigation tool, with NASM.
#   make          builds vfd.com and build/vfdtrace.com
#   make test     tests them on GR-DOS in QEMU (tests/grdos.sh)
#   make clean

NASM ?= nasm
VERSION := $(shell cat VERSION)

# Test helpers, never part of a release (see each source's header).
HELPERS = build/mbr.bin build/wrtest.com build/hold.com build/hostop.com \
          build/rdsecs.com build/fault.com build/dosdump.com build/bufs.com \
          build/bios13.com build/midswap.com build/vfdx.com build/fg.com \
          build/kbspy.com build/dirty.com build/wrsecs.com build/wfail.com \
          build/drvstub.com build/wbcache.com build/pwrite.com \
          build/stacks.com

all: vfd.com build/vfdtrace.com

vfd.com: vfd.asm VERSION
	$(NASM) -f bin '-DVERSION="$(VERSION)"' -o $@ vfd.asm

build/vfdtrace.com: tools/vfdtrace.asm
	@mkdir -p build
	$(NASM) -f bin -o $@ $<

build/mbr.bin: tests/mbr.asm
	@mkdir -p build
	$(NASM) -f bin -o $@ $<

build/%.com: tests/%.asm
	@mkdir -p build
	$(NASM) -f bin -o $@ $<

test: vfd.com build/vfdtrace.com $(HELPERS)
	sh tests/grdos.sh $(CURDIR)/vfd.com $(CURDIR)/build

clean:
	rm -f vfd.com build/vfdtrace.com $(HELPERS)

.PHONY: all test clean

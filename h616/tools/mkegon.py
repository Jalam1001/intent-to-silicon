#!/usr/bin/env python3
"""mkegon.py - finish an Allwinner eGON BOOT0 image and wrap it in an SD image.

  mkegon.py BOOT0-RAW BOOT0-OUT SDCARD-OUT [SDCARD-SIZE]

BOOT0-RAW is the linked binary whose first 0x60 bytes are the eGON header
written by h616/firmware/boot.s. This tool pads it to a multiple of 512
bytes, fills in the length and the checksum (sum of all 32-bit words with
the checksum field read as 0x5F0A6C39, as in U-Boot's tools/sunxi_egon.c),
and writes:
  BOOT0-OUT   the finished BOOT0 (what goes 8 KiB into a real microSD card)
  SDCARD-OUT  a raw SD card image of SDCARD-SIZE bytes (default 65536, a
              power of two as QEMU requires) with BOOT0 at 8 KiB.
Standard library only.
"""
import struct
import sys

STAMP = 0x5F0A6C39
MAX_BOOT0 = 48 * 1024          # SRAM A1 + the first 16 KiB of SRAM C
SD_OFFSET = 8 * 1024


def main(argv):
    if len(argv) not in (4, 5):
        sys.exit(__doc__)
    raw, boot0_out, sd_out = argv[1:4]
    sd_size = int(argv[4]) if len(argv) == 5 else 65536
    b = bytearray(open(raw, 'rb').read())
    if b[4:12] != b'eGON.BT0':
        sys.exit('mkegon.py: %s has no eGON.BT0 header' % raw)
    b += b'\0' * ((-len(b)) % 512)
    if len(b) > MAX_BOOT0:
        sys.exit('mkegon.py: BOOT0 is %d bytes, the limit is %d' % (len(b), MAX_BOOT0))
    struct.pack_into('<I', b, 16, len(b))
    struct.pack_into('<I', b, 12, STAMP)
    csum = sum(struct.unpack('<%dI' % (len(b) // 4), b)) & 0xFFFFFFFF
    struct.pack_into('<I', b, 12, csum)
    if sd_size & (sd_size - 1) or sd_size < SD_OFFSET + len(b):
        sys.exit('mkegon.py: SD size must be a power of two that holds BOOT0')
    open(boot0_out, 'wb').write(b)
    sd = bytearray(sd_size)
    sd[SD_OFFSET:SD_OFFSET + len(b)] = b
    open(sd_out, 'wb').write(sd)
    print('BOOT0 %d bytes, checksum 0x%08x' % (len(b), csum))


if __name__ == '__main__':
    main(sys.argv)

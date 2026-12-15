| Part | Bytes |
|---|---:|
| eGON BOOT0 header (read by the H616 boot ROM) | 96 |
| Boot stage (EL3 to EL1) | 799 |
| Kernel (EL1), code and read-only data | 8,100 |
| Calculator (EL0), header, code and data | 8,303 |
| Padding (kernel code page for W^X, 512-byte sectors) | 1,134 |
| **boot0-h616.bin** | 18,432 |
| sdcard-h616.img (BOOT0 at 8 KiB, padded to a power of two for QEMU) | 65,536 |
| SRAM in use while the calculator runs (no DRAM used) | 92,160 |

| Part | Code | Read-only data | Bytes in image |
|---|---:|---:|---:|
| Boot stage (firmware/boot.s) | 408 | 166 | 574 |
| Kernel (kernel/*.s) | 7368 | 1591 | 8959 |
| Calculator (EL0 app) | 1252 | 632 | 1884 |
| Application header (metadata) | | | 64 |
| Page alignment padding | | | 2567 |
| **system.img, the file QEMU loads** | | | **14048** |

Runtime memory used: 126976 bytes (124 KiB): kernel image pages 16384, kernel variables 4096, kernel stack 16384, page tables 16384, calculator code and data 8192, calculator stack 65536.

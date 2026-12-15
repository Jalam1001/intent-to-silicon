Intent to Silicon - Raspberry Pi 3 Model B SD card

NOT YET TESTED ON A PHYSICAL BOARD. These are the files the Raspberry Pi
firmware needs to start system.img. Physical boot is a separate milestone.

What you need
  - Raspberry Pi 3 Model B and a 5 V 2.5 A micro-USB supply
  - a microSD card (any size), formatted FAT32 (MBR partition table,
    one FAT32 partition; a new card usually already is)
  - a 3.3 V USB serial adapter (not 5 V) for the console

Copy every file in this folder to the root of the card's FAT32 partition:
  bootcode.bin  start.elf  fixup.dat   Raspberry Pi boot firmware (closed,
                                       Broadcom; see LICENCE.broadcom)
  config.txt                           tells the firmware to start system.img
                                       in 64-bit mode at 0x80000
  system.img                           our whole system: boot stage, kernel,
                                       calculator
Then put the card in the Pi.

Console wiring (Pi header pin numbers)
  pin 6  GND           -> adapter GND
  pin 8  GPIO14 (TXD)  -> adapter RX
  pin 10 GPIO15 (RXD)  -> adapter TX
  Do not connect the adapter's 5 V or 3.3 V pin if the Pi has its own supply.

Open the serial port at 115200 baud, 8 data bits, no parity, 1 stop bit, for
example in Termux with a USB OTG cable, or on a computer:
  picocom -b 115200 /dev/ttyUSB0
Then power the Pi. You should see "Intent to Silicon v..." and the
calculator prompt. Type exit to halt the board.

Check the files with: sha256sum -c SHA256SUMS

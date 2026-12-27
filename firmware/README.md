# Beacon call display

A round desk display that shows when you're on a call. It joins Home Assistant
over Zigbee (ZHA) as "DIY CallDisplay" and is always powered over USB-C.

- **Board:** Seeed Studio XIAO ESP32C6
- **Display:** Teyleten Robot 1.28" round TFT, 240 × 240, GC9A01 driver, 7 pins

## Wiring

These match the pin defines at the top of `CallDisplay/CallDisplay.ino`.

| Display pin | XIAO pin | GPIO |
|---|---|---|
| VCC | 3V3 | – |
| GND | GND | – |
| SCL | D8 | 19 |
| SDA | D10 | 18 |
| DC | D3 | 21 |
| CS | D2 | 2 |
| RST | D1 | 1 |

VCC goes to **3V3**, not the 5V/VBUS pin two pads away.

## Building

Arduino IDE → Tools:

| Setting | Value |
|---|---|
| Board | XIAO_ESP32C6 (Espressif esp32 core 3.x) |
| Zigbee mode | Zigbee ZCZR (coordinator/router) |
| Partition scheme | Zigbee ZCZR 4MB with spiffs |

Libraries: LVGL 9.6.0 and GFX Library for Arduino 1.6.8. Copy `lv_conf.h` into
your Arduino `libraries/` folder, next to the `lvgl` folder (not inside it).

`CallDisplay/partitions.csv` keeps the memory layout the display was first set
up with. Newer esp32 cores moved the Zigbee storage, and uploading with their
layout would make the display forget its pairing, so leave that file in place.

## Pairing

Put ZHA in "add device" mode, then power the display. To reset it and pair
again, hold the **BOOT** button for 3 seconds.

## Screens

The **On call** switch overrides everything with the call screen. Otherwise the
**Screen** number picks one: 0 Clock, 1 Value, 2 Focus, 3 Away, 4 Dark.

Once Home Assistant has sent a **Value**, Clock shows it under the time.

Text is set in Inter at 14, 20 and 52 px, with basic characters plus `°` (and `•`
at 14 and 20). The call timer has its own 24 px digits. The fonts and icons are in
`CallDisplay/src/`; each font file starts with the `lv_font_conv` command that made
it, for adding sizes or characters. Inter is under the SIL Open Font License
(`Inter-OFL.txt`).

## Soldering

You need: a temperature-controlled iron with a small chisel or cone tip, 0.6–0.8 mm
rosin-core solder, 26–30 AWG stranded silicone wire, wire strippers, flux,
flush cutters and heat-shrink. A multimeter is strongly recommended.

1. **Take a photo** of the working Dupont setup, then unplug USB. Never solder
   while it's powered.
2. **Cut seven wires**, about 80 mm each or whatever the case needs plus some
   slack. Use a different color for each; keep red for VCC and black for GND.
3. **Strip and tin** about 2 mm at each end.
4. **Set the iron** to about 350 °C for leaded solder, or 370 °C for lead-free.
5. **Solder the display end.** If it already has header pins, leave them on:
   slide on heat-shrink, lay the tinned wire along the pin, heat both for 1–2
   seconds, then shrink the tubing over the joint. Pulling the header off risks
   lifting pads.
6. **Solder the XIAO end.** With no headers fitted, push each wire through its
   hole and solder it from the other side. With headers fitted, do the same as
   the display. Keep solder and heat away from the antenna end of the board.
7. **Check before power.** With the multimeter on continuity: each wire should
   beep end to end, neighboring pins shouldn't beep, and 3V3 to GND must not
   beep.
8. **Power it from USB** and test every screen before it goes in the case.
9. **Secure the wires** with a small zip tie or tape so a tug doesn't pull on
   the joints.

A good joint is shiny (slightly dull if lead-free) and slopes smoothly onto the
pad. A ball sitting on top is a cold joint: add flux and reheat it.

Work somewhere ventilated, wear eye protection when clipping leads, and wash
your hands afterward.

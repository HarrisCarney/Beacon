/*
  CallDisplay (Zigbee + LVGL) — XIAO ESP32-C6 + 1.28" GC9A01 round display

  Joins your Zigbee network as a mains-powered ROUTER and shows up in Home
  Assistant (ZHA) with three controls:

    Endpoint 10  "On call"  switch   on -> ON A CALL screen (overrides everything)
    Endpoint 11  "Screen"   number   which idle screen to show (0..SCREEN_COUNT-1)
    Endpoint 12  "Value"    number   a value for the Value screen (e.g. outside temp)

  Idle screens (built in buildScreens(); add your own the same way):
    0 Clock   1 Value   2 Focus   3 Away   4 Dark

  The UI is LVGL 9: each screen is a tree of widgets (labels, arcs, boxes) with
  CSS-like style properties, and screens cross-fade when they change.

  Arduino IDE -> Tools:
    Board:             XIAO_ESP32C6           (esp32 core by Espressif, 3.x)
    Zigbee mode:       Zigbee ZCZR (coordinator/router)
    Partition scheme:  Zigbee ZCZR 4MB with spiffs
  Libraries: "lvgl" 9.x (put lv_conf.h next to it, see README)
             "GFX Library for Arduino" by moononournation, 1.6+
  Verified to compile with esp32 core 3.3.2, LVGL 9.6.0, Arduino_GFX 1.6.8.

  Pairing: put ZHA in "add device" mode, then power the display.
  Re-pair / factory reset: hold the BOOT button for 3 seconds.
*/

#ifndef ZIGBEE_MODE_ZCZR
#error "Select Tools -> Zigbee mode -> Zigbee ZCZR (coordinator/router)"
#endif

#include "Zigbee.h"
#include <Arduino_GFX_Library.h>
#include <lvgl.h>
#include <sys/time.h>
#include <time.h>

// ======================= YOUR SETTINGS =======================
const char *TZ_INFO     = "CST6CDT,M3.2.0,M11.1.0";  // US Central (POSIX TZ string)
const char *VALUE_LABEL = "OUTSIDE";                  // caption on the Value screen
const char *VALUE_UNIT  = "\xC2\xB0" "F";             // "°F"
const int   VALUE_DECIMALS = 0;
// =============================================================

// ---- Display pins (see wiring diagram) ----
#define PIN_SCK   D8    // GPIO19  -> display SCL
#define PIN_MOSI  D10   // GPIO18  -> display SDA
#define PIN_RST   D1    // GPIO1   -> display RST
#define PIN_CS    D2    // GPIO2   -> display CS
#define PIN_DC    D3    // GPIO21  -> display DC

// ---- XIAO ESP32-C6 board pins ----
#define RF_SWITCH_EN   3   // LOW = RF switch enabled
#define RF_ANT_SELECT 14   // LOW = onboard antenna, HIGH = external U.FL
#define BOOT_BUTTON    9   // onboard BOOT button, active LOW

#define SCREEN_W 240
#define SCREEN_H 240

enum ScreenId { SCR_CLOCK = 0, SCR_VALUE, SCR_FOCUS, SCR_AWAY, SCR_DARK, SCREEN_COUNT };

Arduino_DataBus *bus = new Arduino_ESP32SPI(PIN_DC, PIN_CS, PIN_SCK, PIN_MOSI, GFX_NOT_DEFINED);
Arduino_GFX *gfx = new Arduino_GC9A01(bus, PIN_RST, 0 /* rotation 0-3 */, true /* IPS */);

ZigbeePowerOutlet zbCall   = ZigbeePowerOutlet(10);
ZigbeeAnalog      zbScreen = ZigbeeAnalog(11);
ZigbeeAnalog      zbValue  = ZigbeeAnalog(12);

// Written from the Zigbee task, read in loop(). Never touch LVGL from callbacks.
volatile bool  inCall     = false;
volatile int   screenId   = SCR_CLOCK;
volatile float shownValue = NAN;
volatile bool  valueDirty = true;

uint32_t callStartMs    = 0;
bool     timeValid      = false;
uint32_t lastTimeSyncMs = 0;

// ---------------------------------------------------------------- Zigbee callbacks
void onCallChange(bool on) {
  if (on && !inCall) callStartMs = millis();
  inCall = on;
}
void onScreenChange(float v) {
  screenId = constrain((int)lroundf(v), 0, SCREEN_COUNT - 1);
}
void onValueChange(float v) {
  shownValue = v;
  valueDirty = true;
}

// ---------------------------------------------------------------- LVGL <-> display
#define BUF_LINES 40
static uint8_t lvBuf1[SCREEN_W * BUF_LINES * 2];
static uint8_t lvBuf2[SCREEN_W * BUF_LINES * 2];

uint32_t lvTick() { return millis(); }

void lvFlush(lv_display_t *disp, const lv_area_t *a, uint8_t *px) {
  gfx->draw16bitRGBBitmap(a->x1, a->y1, (uint16_t *)px, lv_area_get_width(a), lv_area_get_height(a));
  lv_display_flush_ready(disp);
}

// ---------------------------------------------------------------- UI building blocks
#define HEX(c) lv_color_hex(c)

lv_obj_t *newScreen(uint32_t bgTop, uint32_t bgBottom) {
  lv_obj_t *s = lv_obj_create(NULL);
  lv_obj_remove_flag(s, LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_set_style_bg_opa(s, LV_OPA_COVER, 0);
  lv_obj_set_style_bg_color(s, HEX(bgTop), 0);
  lv_obj_set_style_bg_grad_color(s, HEX(bgBottom), 0);
  lv_obj_set_style_bg_grad_dir(s, LV_GRAD_DIR_VER, 0);
  return s;
}

lv_obj_t *addRing(lv_obj_t *parent, uint32_t color, int width) {
  lv_obj_t *a = lv_arc_create(parent);
  lv_obj_set_size(a, SCREEN_W, SCREEN_H);
  lv_obj_center(a);
  lv_obj_set_style_pad_all(a, 0, 0);
  lv_arc_set_bg_angles(a, 0, 360);
  lv_obj_remove_style(a, NULL, LV_PART_KNOB);
  lv_obj_remove_flag(a, LV_OBJ_FLAG_CLICKABLE);
  lv_obj_set_style_arc_opa(a, LV_OPA_TRANSP, LV_PART_INDICATOR);
  lv_obj_set_style_arc_width(a, width, LV_PART_MAIN);
  lv_obj_set_style_arc_rounded(a, false, LV_PART_MAIN);
  lv_obj_set_style_arc_color(a, HEX(color), LV_PART_MAIN);
  return a;
}

lv_obj_t *addLabel(lv_obj_t *parent, const char *text, const lv_font_t *font,
                   uint32_t color, int y, int letterSpace = 0) {
  lv_obj_t *l = lv_label_create(parent);
  lv_label_set_text(l, text);
  lv_obj_set_style_text_font(l, font, 0);
  lv_obj_set_style_text_color(l, HEX(color), 0);
  lv_obj_set_style_text_letter_space(l, letterSpace, 0);
  lv_obj_align(l, LV_ALIGN_CENTER, 0, y);
  return l;
}

lv_obj_t *addBox(lv_obj_t *parent, int w, int h, int radius, uint32_t color, int x, int y) {
  lv_obj_t *o = lv_obj_create(parent);
  lv_obj_remove_style_all(o);
  lv_obj_set_size(o, w, h);
  lv_obj_set_style_radius(o, radius, 0);
  lv_obj_set_style_bg_color(o, HEX(color), 0);
  lv_obj_set_style_bg_opa(o, LV_OPA_COVER, 0);
  lv_obj_align(o, LV_ALIGN_CENTER, x, y);
  return o;
}

// ---------------------------------------------------------------- screens
lv_obj_t *idleScreens[SCREEN_COUNT];
lv_obj_t *callScreen, *statusScreen;
lv_obj_t *clockTime, *clockDate, *valueText, *callTimer, *statusL1, *statusL2, *callRing;

void pulseRing(void *obj, int32_t v) {
  lv_obj_set_style_arc_color((lv_obj_t *)obj, lv_color_mix(HEX(0xFF2E44), HEX(0x6E0E18), v), LV_PART_MAIN);
}

void buildScreens() {
  const uint32_t GREEN = 0x2BD97C, WHITE = 0xF4F6F8, MUTED = 0x8A93A0;

  // 0 Clock
  lv_obj_t *s = idleScreens[SCR_CLOCK] = newScreen(0x1B2230, 0x0B0E13);
  addRing(s, GREEN, 7);
  addLabel(s, "AVAILABLE", &lv_font_montserrat_14, GREEN, -52, 3);
  clockTime = addLabel(s, "--:--", &lv_font_montserrat_48, WHITE, -6);
  clockDate = addLabel(s, "waiting for time", &lv_font_montserrat_20, MUTED, 36);

  // 1 Value
  s = idleScreens[SCR_VALUE] = newScreen(0x0E1A33, 0x070B14);
  addRing(s, 0x3A7BE0, 7);
  addLabel(s, VALUE_LABEL, &lv_font_montserrat_14, 0x9DB8E8, -52, 3);
  valueText = addLabel(s, "--", &lv_font_montserrat_48, WHITE, -6);
  addLabel(s, "AVAILABLE", &lv_font_montserrat_14, GREEN, 44, 3);

  // 2 Focus
  s = idleScreens[SCR_FOCUS] = newScreen(0x2E1F00, 0x140D00);
  addRing(s, 0xF0A014, 7);
  addLabel(s, "FOCUSING", &lv_font_montserrat_28, WHITE, -10, 2);
  addLabel(s, "knock if urgent", &lv_font_montserrat_14, 0xE8CFA0, 24);

  // 3 Away
  s = idleScreens[SCR_AWAY] = newScreen(0x1A1A1E, 0x0C0C0E);
  addRing(s, 0x6E6E78, 7);
  addLabel(s, "AWAY", &lv_font_montserrat_28, WHITE, -10, 4);
  addLabel(s, "back soon", &lv_font_montserrat_14, MUTED, 24);

  // 4 Dark
  idleScreens[SCR_DARK] = newScreen(0x000000, 0x000000);

  // Call screen
  callScreen = newScreen(0x2A0610, 0x12020A);
  callRing = addRing(callScreen, 0xFF2E44, 9);
  addBox(callScreen, 26, 42, 13, 0xFFFFFF, 0, -62);                // mic capsule
  lv_obj_t *holder = lv_arc_create(callScreen);                    // U-shaped holder
  lv_obj_set_size(holder, 46, 46);
  lv_obj_align(holder, LV_ALIGN_CENTER, 0, -54);
  lv_obj_set_style_pad_all(holder, 0, 0);
  lv_arc_set_bg_angles(holder, 0, 180);
  lv_obj_remove_style(holder, NULL, LV_PART_KNOB);
  lv_obj_remove_flag(holder, LV_OBJ_FLAG_CLICKABLE);
  lv_obj_set_style_arc_opa(holder, LV_OPA_TRANSP, LV_PART_INDICATOR);
  lv_obj_set_style_arc_width(holder, 4, LV_PART_MAIN);
  lv_obj_set_style_arc_color(holder, HEX(0xFFFFFF), LV_PART_MAIN);
  addBox(callScreen, 4, 10, 0, 0xFFFFFF, 0, -26);                  // stem
  addBox(callScreen, 24, 4, 2, 0xFFFFFF, 0, -19);                  // base
  addLabel(callScreen, "ON A CALL", &lv_font_montserrat_28, 0xFFFFFF, 12, 1);
  addLabel(callScreen, "please don't disturb", &lv_font_montserrat_14, 0xFFB4BC, 40);
  callTimer = addLabel(callScreen, "00:00", &lv_font_montserrat_20, 0xFFD6DA, 70);

  lv_anim_t a;
  lv_anim_init(&a);
  lv_anim_set_var(&a, callRing);
  lv_anim_set_exec_cb(&a, pulseRing);
  lv_anim_set_values(&a, 0, 255);
  lv_anim_set_duration(&a, 900);
  lv_anim_set_reverse_duration(&a, 900);
  lv_anim_set_repeat_count(&a, LV_ANIM_REPEAT_INFINITE);
  lv_anim_set_path_cb(&a, lv_anim_path_ease_in_out);
  lv_anim_start(&a);

  // Boot / pairing status
  statusScreen = newScreen(0x000000, 0x000000);
  statusL1 = addLabel(statusScreen, "Starting", &lv_font_montserrat_20, 0xFFFFFF, -10);
  statusL2 = addLabel(statusScreen, "", &lv_font_montserrat_14, 0x9AA0A8, 18);
}

void showStatus(const char *l1, const char *l2) {
  lv_label_set_text(statusL1, l1);
  lv_label_set_text(statusL2, l2);
  if (lv_screen_active() != statusScreen) lv_screen_load(statusScreen);
  lv_timer_handler();
}

void showScreen(lv_obj_t *s) {
  if (lv_screen_active() != s) lv_screen_load_anim(s, LV_SCREEN_LOAD_ANIM_FADE_IN, 250, 0, false);
}

// ---------------------------------------------------------------- live data
void syncTimeFromCoordinator() {
  lastTimeSyncMs = millis();
  struct tm t = zbCall.getTime();          // UTC from the coordinator
  if (t.tm_year + 1900 < 2024) return;     // no answer / not set
  t.tm_isdst = 0;
  setenv("TZ", "UTC0", 1); tzset();
  struct timeval tv = { mktime(&t), 0 };
  settimeofday(&tv, nullptr);
  setenv("TZ", TZ_INFO, 1); tzset();
  timeValid = true;
}

void updateLiveLabels() {
  static int lastMin = -1;
  static uint32_t lastSec = UINT32_MAX;

  if (timeValid) {
    time_t now = time(nullptr);
    struct tm t; localtime_r(&now, &t);
    if (t.tm_min != lastMin) {
      lastMin = t.tm_min;
      int h12 = t.tm_hour % 12; if (h12 == 0) h12 = 12;
      lv_label_set_text_fmt(clockTime, "%d:%02d", h12, t.tm_min);
      char buf[24];
      strftime(buf, sizeof(buf), "%a, %b %d", &t);
      lv_label_set_text(clockDate, buf);
    }
  }

  if (valueDirty) {
    valueDirty = false;
    char buf[24];
    float v = shownValue;
    if (isnan(v)) snprintf(buf, sizeof(buf), "--");
    else          snprintf(buf, sizeof(buf), "%.*f%s", VALUE_DECIMALS, v, VALUE_UNIT);
    lv_label_set_text(valueText, buf);
  }

  if (inCall) {
    uint32_t sec = (millis() - callStartMs) / 1000;
    if (sec != lastSec) {
      lastSec = sec;
      if (sec >= 3600) lv_label_set_text_fmt(callTimer, "%lu:%02lu:%02lu", sec / 3600, (sec / 60) % 60, sec % 60);
      else             lv_label_set_text_fmt(callTimer, "%02lu:%02lu", sec / 60, sec % 60);
    }
  } else {
    lastSec = UINT32_MAX;
  }
}

// ---------------------------------------------------------------- setup / loop
void checkResetButton() {
  static uint32_t pressedAt = 0;
  if (digitalRead(BOOT_BUTTON) == LOW) {
    if (!pressedAt) pressedAt = millis();
    else if (millis() - pressedAt > 3000) { showStatus("Resetting", "re-pair in Home Assistant"); Zigbee.factoryReset(); }
  } else {
    pressedAt = 0;
  }
}

void setup() {
  Serial.begin(115200);
  pinMode(BOOT_BUTTON, INPUT_PULLUP);
  pinMode(RF_SWITCH_EN, OUTPUT);  digitalWrite(RF_SWITCH_EN, LOW);
  pinMode(RF_ANT_SELECT, OUTPUT); digitalWrite(RF_ANT_SELECT, LOW);   // onboard antenna

  if (!gfx->begin(40000000)) Serial.println("Display init failed");
  gfx->fillScreen(RGB565_BLACK);

  lv_init();
  lv_tick_set_cb(lvTick);
  lv_display_t *disp = lv_display_create(SCREEN_W, SCREEN_H);
  lv_display_set_flush_cb(disp, lvFlush);
  lv_display_set_buffers(disp, lvBuf1, lvBuf2, sizeof(lvBuf1), LV_DISPLAY_RENDER_MODE_PARTIAL);
  buildScreens();
  showStatus("Starting Zigbee", "");

  zbCall.setManufacturerAndModel("DIY", "CallDisplay");
  zbCall.setPowerSource(ZB_POWER_SOURCE_MAINS);
  zbCall.addTimeCluster();
  zbCall.onPowerOutletChange(onCallChange);

  zbScreen.addAnalogOutput();
  zbScreen.setAnalogOutputDescription("Screen");
  zbScreen.setAnalogOutputResolution(1);
  zbScreen.setAnalogOutputMinMax(0, SCREEN_COUNT - 1);
  zbScreen.onAnalogOutputChange(onScreenChange);

  zbValue.addAnalogOutput();
  zbValue.setAnalogOutputDescription("Value");
  zbValue.setAnalogOutputResolution(0.1);
  zbValue.setAnalogOutputMinMax(-1000, 100000);
  zbValue.onAnalogOutputChange(onValueChange);

  Zigbee.addEndpoint(&zbCall);
  Zigbee.addEndpoint(&zbScreen);
  Zigbee.addEndpoint(&zbValue);

  if (!Zigbee.begin(ZIGBEE_ROUTER)) {
    showStatus("Zigbee failed", "restarting...");
    delay(3000);
    ESP.restart();
  }

  showStatus("Pairing...", "add device in Home Assistant");
  while (!Zigbee.connected()) {
    checkResetButton();
    lv_timer_handler();
    delay(20);
  }
  showStatus("Connected", "");
  syncTimeFromCoordinator();
}

void loop() {
  checkResetButton();

  // Re-sync the clock every 6 h (every 30 s until the first success)
  uint32_t syncEvery = timeValid ? 6UL * 3600 * 1000 : 30000;
  if (millis() - lastTimeSyncMs > syncEvery) syncTimeFromCoordinator();

  updateLiveLabels();
  showScreen(inCall ? callScreen : idleScreens[screenId]);

  lv_timer_handler();
  delay(5);
}

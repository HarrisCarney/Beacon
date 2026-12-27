/*
  CallDisplay (Zigbee + LVGL) — XIAO ESP32-C6 + 1.28" GC9A01 round display

  Joins your Zigbee network as a mains-powered ROUTER and shows up in Home
  Assistant (ZHA) with three controls:

    Endpoint 10  "On call"  switch   on -> ON A CALL screen (overrides everything)
    Endpoint 11  "Screen"   number   which idle screen to show (0..SCREEN_COUNT-1)
    Endpoint 12  "Value"    number   a value for the Value screen (e.g. outside temp)

  Idle screens (built in buildScreens(); add your own the same way):
    0 Clock   1 Value   2 Focus   3 Away   4 Dark
  Once a Value has arrived, Clock shows it too, under the time.

  The UI is LVGL 9: each screen is a tree of widgets (labels, icons, boxes) with
  CSS-like style properties, and screens cross-fade when they change. The fonts
  and icons are in src/.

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
#include "src/assets.h"

// ======================= YOUR SETTINGS =======================
const char *TZ_INFO     = "CST6CDT,M3.2.0,M11.1.0";  // US Central (POSIX TZ string)
const char *VALUE_LABEL = "Outside";                  // caption for the value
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

const uint32_t WHITE = 0xFFFFFF, GREY = 0x9E9E9E, RED = 0xFF4552, DARK_RED = 0x701820,
               GREEN = 0x45D480, BLUE = 0x5C8FFF, PURPLE = 0xA08CFF, AMBER = 0xFFB340;

lv_obj_t *newScreen() {
  lv_obj_t *s = lv_obj_create(NULL);
  lv_obj_remove_flag(s, LV_OBJ_FLAG_SCROLLABLE);
  lv_obj_set_style_bg_opa(s, LV_OPA_COVER, 0);
  lv_obj_set_style_bg_color(s, HEX(0x000000), 0);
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

// Centered text. `baseline` is how far down the screen the letters stand, in pixels.
lv_obj_t *addLabel(lv_obj_t *parent, const char *text, const lv_font_t *font,
                   uint32_t color, int baseline, int letterSpace = 0) {
  lv_obj_t *l = lv_label_create(parent);
  lv_label_set_text(l, text);
  lv_obj_set_style_text_font(l, font, 0);
  lv_obj_set_style_text_color(l, HEX(color), 0);
  lv_obj_set_style_text_letter_space(l, letterSpace, 0);
  lv_obj_align(l, LV_ALIGN_TOP_MID, 0, baseline - (font->line_height - font->base_line));
  return l;
}

lv_obj_t *addBig(lv_obj_t *parent, const char *text, int baseline) {
  return addLabel(parent, text, &inter_52, WHITE, baseline, -1);
}
lv_obj_t *addTitle(lv_obj_t *parent, const char *text, int baseline) {
  return addLabel(parent, text, &inter_20, WHITE, baseline);
}
lv_obj_t *addSmall(lv_obj_t *parent, const char *text, int baseline, uint32_t color = GREY) {
  return addLabel(parent, text, &inter_14, color, baseline);
}

lv_obj_t *addIcon(lv_obj_t *parent, const lv_image_dsc_t *icon, uint32_t color, int top) {
  lv_obj_t *i = lv_image_create(parent);
  lv_image_set_src(i, icon);
  lv_obj_set_style_image_recolor(i, HEX(color), 0);
  lv_obj_set_style_image_recolor_opa(i, LV_OPA_COVER, 0);
  lv_obj_align(i, LV_ALIGN_TOP_MID, 0, top);
  return i;
}

// Green dot and "Available"
void addAvailable(lv_obj_t *parent, int baseline) {
  const int DOT = 6, GAP = 6;
  lv_obj_t *l = addSmall(parent, "Available", baseline, GREEN);
  lv_obj_set_style_translate_x(l, (DOT + GAP) / 2, 0);
  lv_obj_update_layout(l);
  lv_obj_t *dot = lv_obj_create(parent);
  lv_obj_remove_style_all(dot);
  lv_obj_set_size(dot, DOT, DOT);
  lv_obj_set_style_radius(dot, LV_RADIUS_CIRCLE, 0);
  lv_obj_set_style_bg_color(dot, HEX(GREEN), 0);
  lv_obj_set_style_bg_opa(dot, LV_OPA_COVER, 0);
  lv_obj_align(dot, LV_ALIGN_TOP_MID, -(lv_obj_get_width(l) + GAP) / 2, baseline - 8);
}

// ---------------------------------------------------------------- screens
lv_obj_t *idleScreens[SCREEN_COUNT];
lv_obj_t *overviewScreen, *callScreen, *statusScreen;
lv_obj_t *clockTime, *clockDate, *overTime, *overDate, *overValue, *valueText;
lv_obj_t *callTimer, *statusL1, *statusL2, *callRing;

void pulseRing(void *obj, int32_t v) {
  lv_obj_set_style_arc_color((lv_obj_t *)obj, lv_color_mix(HEX(RED), HEX(DARK_RED), v), LV_PART_MAIN);
}

void buildScreens() {
  // 0 Clock
  lv_obj_t *s = idleScreens[SCR_CLOCK] = newScreen();
  addAvailable(s, 78);
  clockTime = addBig(s, "--:--", 137);
  clockDate = addSmall(s, "Waiting for time", 170);

  // Takes the place of Clock once there is a value to show
  s = overviewScreen = newScreen();
  overDate = addSmall(s, "Waiting for time", 68);
  overTime = addBig(s, "--:--", 124);
  overValue = addSmall(s, "", 156, WHITE);
  addAvailable(s, 181);

  // 1 Value
  s = idleScreens[SCR_VALUE] = newScreen();
  addSmall(s, VALUE_LABEL, 78);
  valueText = addBig(s, "--", 137);
  addAvailable(s, 170);

  // 2 Focus
  s = idleScreens[SCR_FOCUS] = newScreen();
  addIcon(s, &icon_moon_48, PURPLE, 62);
  addTitle(s, "Focusing", 145);
  addSmall(s, "Knock if urgent", 167);

  // 3 Away
  s = idleScreens[SCR_AWAY] = newScreen();
  addIcon(s, &icon_cup_48, AMBER, 62);
  addTitle(s, "Away", 145);
  addSmall(s, "Back soon", 167);

  // 4 Dark
  idleScreens[SCR_DARK] = newScreen();

  // Call screen
  callScreen = newScreen();
  callRing = addRing(callScreen, RED, 4);
  addIcon(callScreen, &icon_ball_40, RED, 50);
  addTitle(callScreen, "On a call", 121);
  addSmall(callScreen, "Do not disturb", 142);
  callTimer = addLabel(callScreen, "00:00", &inter_24_digits, RED, 181);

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
  statusScreen = newScreen();
  addIcon(statusScreen, &icon_ball_46, BLUE, 63);
  statusL1 = addTitle(statusScreen, "Starting", 145);
  statusL2 = addSmall(statusScreen, "", 167);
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

lv_obj_t *idleScreen() {
  if (screenId == SCR_CLOCK && !isnan(shownValue)) return overviewScreen;
  return idleScreens[screenId];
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
      lv_label_set_text_fmt(overTime, "%d:%02d", h12, t.tm_min);
      char month[12];
      strftime(month, sizeof(month), "%a, %b", &t);
      lv_label_set_text_fmt(clockDate, "%s %d", month, t.tm_mday);
      lv_label_set_text_fmt(overDate, "%s %d", month, t.tm_mday);
    }
  }

  if (valueDirty) {
    valueDirty = false;
    char buf[24];
    float v = shownValue;
    if (isnan(v)) snprintf(buf, sizeof(buf), "--");
    else          snprintf(buf, sizeof(buf), "%.*f%s", VALUE_DECIMALS, v, VALUE_UNIT);
    lv_label_set_text(valueText, buf);

    // "72°F outside": the caption reads on from the number, unless it's like "CO2"
    char label[24];
    snprintf(label, sizeof(label), "%s", VALUE_LABEL);
    if (label[0] && islower((unsigned char)label[1])) label[0] = tolower((unsigned char)label[0]);
    lv_label_set_text_fmt(overValue, "%s %s", buf, label);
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
    else if (millis() - pressedAt > 3000) { showStatus("Resetting", "Add in Home Assistant again"); Zigbee.factoryReset(); }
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
  showStatus("Starting", "");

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
    showStatus("Zigbee failed", "Restarting");
    delay(3000);
    ESP.restart();
  }

  showStatus("Pairing", "Add in Home Assistant");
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
  showScreen(inCall ? callScreen : idleScreen());

  lv_timer_handler();
  delay(5);
}
